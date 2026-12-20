//! How the user uses each album inside Sentei, to show the albums in the
//! order the user reaches for them: one 32-byte slot per album used.
//!
//! Slot layout:
//!
//! | bytes  | field    | type                                      |
//! |--------|----------|-------------------------------------------|
//! | 0..16  | key      | the album's [`Key`]                       |
//! | 16..20 | count    | u32 LE: photos added from Sentei          |
//! | 20..28 | last     | i64 LE: last use, seconds since 1970      |
//! | 28..32 | reserved | zero                                      |
//!
//! An album without a slot was never used. Only use inside Sentei counts:
//! the system does not say when a photo was added to an album.

use std::collections::HashMap;
use std::io;
use std::path::Path;

use crate::key::Key;
use crate::store::{SLOT_SIZE, Store};

const MAGIC: [u8; 4] = *b"SENA";
const VERSION: u16 = 1;
const KEY_SIZE: usize = 16;
const COUNT: usize = 16;
const LAST: usize = 20;

/// How much an album was used.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct Use {
    pub count: u32,
    /// Seconds since 1970.
    pub last: i64,
}

pub struct Albums {
    store: Store,
    /// Where each used album is, and its use.
    slots: HashMap<Key, (usize, Use)>,
    /// The last use of all.
    latest: i64,
}

impl Albums {
    /// Opens the file at `path`, creating it if it does not exist.
    ///
    /// # Errors
    /// I/O failures, or a file that is not this one or of this version.
    pub fn open(path: impl AsRef<Path>) -> io::Result<Self> {
        let (store, parsed) = Store::open(path, MAGIC, VERSION, parse)?;
        let slots = parsed
            .into_iter()
            .enumerate()
            .map(|(index, (key, used))| (key, (index, used)))
            .collect::<HashMap<_, _>>();
        let latest = slots.values().map(|s| s.1.last).max().unwrap_or(0);
        Ok(Self {
            store,
            slots,
            latest,
        })
    }

    #[must_use]
    pub fn get(&self, key: Key) -> Use {
        self.slots.get(&key).map_or(Use::default(), |s| s.1)
    }

    /// Counts one more photo added to the album at `now`. Two uses in the
    /// same second still keep their order.
    ///
    /// # Errors
    /// I/O failures; on error nothing changes in memory.
    pub fn used(&mut self, key: Key, now: i64) -> io::Result<()> {
        let (index, old) = self
            .slots
            .get(&key)
            .copied()
            .unwrap_or((self.slots.len(), Use::default()));
        let used = Use {
            count: old.count.saturating_add(1),
            last: now.max(self.latest + 1),
        };
        self.store.write_at(index, &slot(key, used))?;
        self.slots.insert(key, (index, used));
        self.latest = used.last;
        Ok(())
    }

    /// The positions of `keys` in the order to show them: first the last
    /// album used, then by how much they were used, then the ones never
    /// used, in the order given.
    #[must_use]
    pub fn order(&self, keys: &[Key]) -> Vec<u32> {
        let mut order: Vec<(u32, Use)> =
            (0u32..).zip(keys).map(|(i, k)| (i, self.get(*k))).collect();
        // Stable, so ties and the unused keep the given order.
        order.sort_by_key(|(_, u)| {
            (
                u.count == 0,
                !(u.count > 0 && u.last == self.latest),
                std::cmp::Reverse(u.count),
                std::cmp::Reverse(u.last),
            )
        });
        order.into_iter().map(|o| o.0).collect()
    }
}

fn slot(key: Key, used: Use) -> [u8; SLOT_SIZE] {
    let mut bytes = [0; SLOT_SIZE];
    bytes[..KEY_SIZE].copy_from_slice(&key.0);
    bytes[COUNT..LAST].copy_from_slice(&used.count.to_le_bytes());
    bytes[LAST..LAST + 8].copy_from_slice(&used.last.to_le_bytes());
    bytes
}

#[allow(clippy::unnecessary_wraps)] // `Store::open` takes a parser that can fail.
fn parse(bytes: &[u8; SLOT_SIZE]) -> io::Result<(Key, Use)> {
    let mut key = [0; KEY_SIZE];
    key.copy_from_slice(&bytes[..KEY_SIZE]);
    let mut count = [0; 4];
    count.copy_from_slice(&bytes[COUNT..LAST]);
    let mut last = [0; 8];
    last.copy_from_slice(&bytes[LAST..LAST + 8]);
    Ok((
        Key(key),
        Use {
            count: u32::from_le_bytes(count),
            last: i64::from_le_bytes(last),
        },
    ))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn last_used_first_then_most_used_then_the_rest() {
        let path = std::env::temp_dir().join(format!("sentei-albums-{}.sti", std::process::id()));
        let _ = std::fs::remove_file(&path);
        let keys: Vec<Key> = (0..5).map(|i| Key::of(&format!("album{i}"))).collect();
        let mut a = Albums::open(&path).unwrap();
        a.used(keys[3], 10).unwrap();
        a.used(keys[3], 11).unwrap();
        a.used(keys[3], 12).unwrap();
        a.used(keys[1], 13).unwrap();
        a.used(keys[4], 20).unwrap();
        a.used(keys[1], 14).unwrap();
        a.used(keys[0], 21).unwrap();
        a.used(keys[2], 21).unwrap();
        let size = std::fs::metadata(&path).unwrap().len();
        let a = Albums::open(&path).unwrap();
        assert_eq!(std::fs::metadata(&path).unwrap().len(), size);
        assert_eq!(a.get(keys[3]), Use { count: 3, last: 12 });
        assert_eq!(a.get(keys[2]).last, 23);
        assert_eq!(a.order(&keys), [2, 3, 1, 0, 4]);
        assert_eq!(a.order(&keys[..2]), [1, 0]);
        assert_eq!(a.order(&[]), Vec::<u32>::new());
        std::fs::remove_file(&path).unwrap();
    }
}
