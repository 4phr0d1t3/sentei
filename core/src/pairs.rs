//! Pairs of photos already compared, alike or not, so the search for similar
//! photos only compares new pairs: one 32-byte slot per pair.
//!
//! Slot layout:
//!
//! | bytes  | field    | type                                      |
//! |--------|----------|-------------------------------------------|
//! | 0..16  | key      | the pair's [`Key`] (of both identifiers)  |
//! | 16     | alike    | u8: 1 alike, 2 not                        |
//! | 17..32 | reserved | zero                                      |

use std::collections::HashMap;
use std::io;
use std::path::Path;

use crate::key::Key;
use crate::store::{SLOT_SIZE, Store, invalid};

const MAGIC: [u8; 4] = *b"SENP";
const VERSION: u16 = 1;
const KEY_SIZE: usize = 16;
const ALIKE: usize = 16;

pub struct Pairs {
    store: Store,
    /// Where each pair is, and whether its photos are alike.
    slots: HashMap<Key, (usize, bool)>,
}

impl Pairs {
    /// Opens the file at `path`, creating it if it does not exist.
    ///
    /// # Errors
    /// I/O failures, or a file that is not this one or of this version.
    pub fn open(path: impl AsRef<Path>) -> io::Result<Self> {
        let (store, parsed) = Store::open(path, MAGIC, VERSION, parse)?;
        let slots = parsed
            .into_iter()
            .enumerate()
            .map(|(index, (key, alike))| (key, (index, alike)))
            .collect();
        Ok(Self { store, slots })
    }

    /// Whether the pair is alike; `None` if it was never compared.
    #[must_use]
    pub fn get(&self, key: Key) -> Option<bool> {
        self.slots.get(&key).map(|s| s.1)
    }

    /// Saves many pairs with a single flush to disk.
    ///
    /// # Errors
    /// I/O failures; on error nothing changes in memory.
    pub fn set(&mut self, pairs: &[(Key, bool)]) -> io::Result<()> {
        let len = self.slots.len();
        // New pairs go at the end, each once.
        let mut placed: HashMap<Key, usize> = HashMap::new();
        let mut writes = Vec::with_capacity(pairs.len());
        for &(key, alike) in pairs {
            let next = len + placed.len();
            let index = self
                .slots
                .get(&key)
                .map_or_else(|| *placed.entry(key).or_insert(next), |s| s.0);
            writes.push((index, slot(key, alike)));
        }
        self.store.write_each(&writes)?;
        for &(key, alike) in pairs {
            let index = self.slots.get(&key).map_or_else(|| placed[&key], |s| s.0);
            self.slots.insert(key, (index, alike));
        }
        Ok(())
    }
}

fn slot(key: Key, alike: bool) -> [u8; SLOT_SIZE] {
    let mut bytes = [0; SLOT_SIZE];
    bytes[..KEY_SIZE].copy_from_slice(&key.0);
    bytes[ALIKE] = if alike { 1 } else { 2 };
    bytes
}

fn parse(bytes: &[u8; SLOT_SIZE]) -> io::Result<(Key, bool)> {
    let mut key = [0; KEY_SIZE];
    key.copy_from_slice(&bytes[..KEY_SIZE]);
    let alike = match bytes[ALIKE] {
        1 => true,
        2 => false,
        _ => return Err(invalid("unknown pair")),
    };
    Ok((Key(key), alike))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn pairs_survive_reopening() {
        let path = std::env::temp_dir().join(format!("sentei-pairs-{}.sti", std::process::id()));
        let _ = std::fs::remove_file(&path);
        let (a, b, c) = (Key::of("a\nb"), Key::of("b\nc"), Key::of("c\nd"));
        let mut p = Pairs::open(&path).unwrap();
        p.set(&[(a, true), (b, false), (a, false)]).unwrap();
        p.set(&[(c, true), (b, true)]).unwrap();
        assert_eq!(std::fs::metadata(&path).unwrap().len(), 8 + 3 * 32);
        let p = Pairs::open(&path).unwrap();
        assert_eq!(p.get(a), Some(false));
        assert_eq!(p.get(b), Some(true));
        assert_eq!(p.get(c), Some(true));
        assert_eq!(p.get(Key::of("x\ny")), None);
        std::fs::remove_file(&path).unwrap();
    }
}
