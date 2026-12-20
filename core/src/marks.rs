//! The file of decisions: one 32-byte slot per photo the user decided about.
//! Deciding writes only that slot, and loading is a single read.
//!
//! Slot layout:
//!
//! | bytes  | field    | type                                          |
//! |--------|----------|-----------------------------------------------|
//! | 0..16  | key      | the photo's [`Key`]                           |
//! | 16     | decision | u8: 0 free slot, 1 keep, 2 delete             |
//! | 17..32 | reserved | zero                                          |
//!
//! A photo without a slot is undecided. Free slots are used again, so the
//! file only grows with the number of photos decided at once.

use std::collections::HashMap;
use std::io;
use std::path::Path;

use crate::key::Key;
use crate::store::{SLOT_SIZE, Store, invalid};

const MAGIC: [u8; 4] = *b"SENM";
const VERSION: u16 = 1;
const KEY_SIZE: usize = 16;
const DECISION: usize = 16;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum Decision {
    #[default]
    Undecided = 0,
    Keep = 1,
    Delete = 2,
}

pub struct Marks {
    store: Store,
    /// Where each decided photo is, and its decision.
    slots: HashMap<Key, (usize, Decision)>,
    free: Vec<usize>,
    /// Slots in the file, free ones included.
    len: usize,
}

impl Marks {
    /// Opens the file at `path`, creating it if it does not exist.
    ///
    /// # Errors
    /// I/O failures, or a file that is not this one or of this version.
    pub fn open(path: impl AsRef<Path>) -> io::Result<Self> {
        let (store, parsed) = Store::open(path, MAGIC, VERSION, parse)?;
        let mut marks = Self {
            store,
            slots: HashMap::with_capacity(parsed.len()),
            free: Vec::new(),
            len: parsed.len(),
        };
        for (index, (key, decision)) in parsed.into_iter().enumerate() {
            if decision == Decision::Undecided {
                marks.free.push(index);
            } else {
                marks.slots.insert(key, (index, decision));
            }
        }
        Ok(marks)
    }

    #[must_use]
    pub fn get(&self, key: Key) -> Decision {
        self.slots.get(&key).map_or(Decision::Undecided, |s| s.1)
    }

    /// Saves the decision about a photo; `Undecided` frees its slot.
    ///
    /// # Errors
    /// I/O failures; on error nothing changes in memory.
    pub fn set(&mut self, key: Key, decision: Decision) -> io::Result<()> {
        let old = self.slots.get(&key).copied();
        if old.map_or(Decision::Undecided, |s| s.1) == decision {
            return Ok(());
        }
        let index = old
            .map(|s| s.0)
            .or_else(|| self.free.last().copied())
            .unwrap_or(self.len);
        self.store.write_at(index, &slot(key, decision))?;
        if decision == Decision::Undecided {
            self.slots.remove(&key);
            self.free.push(index);
            return Ok(());
        }
        if old.is_none() && self.free.pop().is_none() {
            self.len += 1;
        }
        self.slots.insert(key, (index, decision));
        Ok(())
    }

    /// Every photo with this decision.
    #[must_use]
    pub fn with(&self, decision: Decision) -> Vec<Key> {
        self.slots
            .iter()
            .filter(|(_, s)| s.1 == decision)
            .map(|(k, _)| *k)
            .collect()
    }

    /// Forgets many photos with a single flush to disk (once they are
    /// deleted), and returns how many had a decision.
    ///
    /// # Errors
    /// I/O failures; on error nothing changes in memory.
    pub fn forget(&mut self, keys: &[Key]) -> io::Result<usize> {
        let mut found: Vec<(Key, usize)> = keys
            .iter()
            .filter_map(|k| self.slots.get(k).map(|s| (*k, s.0)))
            .collect();
        // The same photo twice would free its slot twice.
        found.sort_unstable_by_key(|f| f.1);
        found.dedup_by_key(|f| f.1);
        let empty: Vec<_> = found.iter().map(|f| (f.1, [0; SLOT_SIZE])).collect();
        self.store.write_each(&empty)?;
        for (key, index) in &found {
            self.slots.remove(key);
            self.free.push(*index);
        }
        Ok(found.len())
    }
}

fn slot(key: Key, decision: Decision) -> [u8; SLOT_SIZE] {
    let mut bytes = [0; SLOT_SIZE];
    if decision != Decision::Undecided {
        bytes[..KEY_SIZE].copy_from_slice(&key.0);
        bytes[DECISION] = decision as u8;
    }
    bytes
}

fn parse(bytes: &[u8; SLOT_SIZE]) -> io::Result<(Key, Decision)> {
    let mut key = [0; KEY_SIZE];
    key.copy_from_slice(&bytes[..KEY_SIZE]);
    let decision = match bytes[DECISION] {
        0 => Decision::Undecided,
        1 => Decision::Keep,
        2 => Decision::Delete,
        _ => return Err(invalid("unknown decision")),
    };
    Ok((Key(key), decision))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn file(name: &str) -> std::path::PathBuf {
        let path =
            std::env::temp_dir().join(format!("sentei-marks-{name}-{}.sti", std::process::id()));
        let _ = std::fs::remove_file(&path);
        path
    }

    #[test]
    fn decisions_survive_reopening() {
        let path = file("reopen");
        let (a, b, c) = (Key::of("a"), Key::of("b"), Key::of("c"));
        let mut m = Marks::open(&path).unwrap();
        m.set(a, Decision::Keep).unwrap();
        m.set(b, Decision::Delete).unwrap();
        m.set(a, Decision::Delete).unwrap();
        let m = Marks::open(&path).unwrap();
        assert_eq!(m.get(a), Decision::Delete);
        assert_eq!(m.get(b), Decision::Delete);
        assert_eq!(m.get(c), Decision::Undecided);
        std::fs::remove_file(&path).unwrap();
    }

    #[test]
    fn free_slots_are_used_again() {
        let path = file("free");
        let keys: Vec<Key> = (0..4).map(|i| Key::of(&format!("p{i}"))).collect();
        let mut m = Marks::open(&path).unwrap();
        for k in &keys[..3] {
            m.set(*k, Decision::Delete).unwrap();
        }
        let size = std::fs::metadata(&path).unwrap().len();
        // Undone, one given twice, and one that was never decided.
        m.set(keys[2], Decision::Undecided).unwrap();
        assert_eq!(m.forget(&[keys[0], keys[0], keys[3]]).unwrap(), 1);
        m.set(keys[0], Decision::Keep).unwrap();
        m.set(keys[3], Decision::Keep).unwrap();
        assert_eq!(std::fs::metadata(&path).unwrap().len(), size);
        let m = Marks::open(&path).unwrap();
        assert_eq!(m.get(keys[0]), Decision::Keep);
        assert_eq!(m.get(keys[1]), Decision::Delete);
        assert_eq!(m.get(keys[2]), Decision::Undecided);
        assert_eq!(m.get(keys[3]), Decision::Keep);
        std::fs::remove_file(&path).unwrap();
    }

    #[test]
    fn a_slot_cut_by_a_crash_is_dropped() {
        let path = file("cut");
        let mut m = Marks::open(&path).unwrap();
        m.set(Key::of("a"), Decision::Keep).unwrap();
        m.set(Key::of("b"), Decision::Keep).unwrap();
        drop(m);
        let bytes = std::fs::read(&path).unwrap();
        std::fs::write(&path, &bytes[..bytes.len() - 5]).unwrap();
        let mut m = Marks::open(&path).unwrap();
        assert_eq!(m.get(Key::of("a")), Decision::Keep);
        assert_eq!(m.get(Key::of("b")), Decision::Undecided);
        m.set(Key::of("b"), Decision::Delete).unwrap();
        assert_eq!(
            Marks::open(&path).unwrap().get(Key::of("b")),
            Decision::Delete
        );
        std::fs::remove_file(&path).unwrap();
    }
}
