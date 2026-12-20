//! The user's preferences: one 32-byte slot in their own file.
//!
//! Slot layout:
//!
//! | bytes | field      | type                                              |
//! |-------|------------|---------------------------------------------------|
//! | 0     | accent     | u8: 0 the system's, n color n - 1, 255 the user's own |
//! | 1..4  | own accent | red, green, blue                                  |
//! | 4     | lock       | u8: 1 asks for Face ID, Touch ID or the passcode on opening |
//! | 5..9  | deleted    | u32, photos deleted with the app so far           |
//! | 9..32 | reserved   | zero                                              |
//!
//! New fields go in reserved bytes, with 0 as their default.

use std::io;
use std::path::Path;

use crate::store::{SLOT_SIZE, Store};

const MAGIC: [u8; 4] = *b"SENS";
const VERSION: u16 = 1;

const ACCENT: usize = 0;
const LOCK: usize = 4;
const DELETED: usize = 5;
/// `accent` for the user's own color.
pub const OWN_ACCENT: u8 = 255;

pub struct Settings {
    store: Store,
    slot: [u8; SLOT_SIZE],
}

impl Settings {
    /// Opens the settings file at `path`, creating it with the defaults if it
    /// does not exist.
    ///
    /// # Errors
    /// I/O failures, or a file that is not a settings file of this version.
    pub fn open(path: impl AsRef<Path>) -> io::Result<Self> {
        let (store, slots) = Store::open(path, MAGIC, VERSION, |b| Ok(*b))?;
        let slot = slots.first().copied().unwrap_or([0; SLOT_SIZE]);
        Ok(Self { store, slot })
    }

    /// The app's accent color: 0 the system's, `n` the app's `n - 1`.
    #[must_use]
    pub fn accent(&self) -> u8 {
        self.slot[ACCENT]
    }

    /// # Errors
    /// I/O failures; on error nothing changes in memory.
    pub fn set_accent(&mut self, value: u8) -> io::Result<()> {
        self.write(ACCENT, &[value])
    }

    /// The user's own accent color, red, green and blue.
    #[must_use]
    pub fn accent_rgb(&self) -> [u8; 3] {
        [self.slot[1], self.slot[2], self.slot[3]]
    }

    /// Makes `rgb` the accent, in one write.
    ///
    /// # Errors
    /// I/O failures; on error nothing changes in memory.
    pub fn set_accent_rgb(&mut self, rgb: [u8; 3]) -> io::Result<()> {
        self.write(ACCENT, &[OWN_ACCENT, rgb[0], rgb[1], rgb[2]])
    }

    /// Whether the app asks for Face ID, Touch ID or the passcode when it
    /// opens.
    #[must_use]
    pub fn locked(&self) -> bool {
        self.slot[LOCK] == 1
    }

    /// # Errors
    /// I/O failures; on error nothing changes in memory.
    pub fn set_locked(&mut self, locked: bool) -> io::Result<()> {
        self.write(LOCK, &[u8::from(locked)])
    }

    /// Photos deleted with the app so far.
    #[must_use]
    pub fn deleted(&self) -> u32 {
        let mut bytes = [0; 4];
        bytes.copy_from_slice(&self.slot[DELETED..DELETED + 4]);
        u32::from_le_bytes(bytes)
    }

    /// # Errors
    /// I/O failures; on error nothing changes in memory.
    pub fn add_deleted(&mut self, count: u32) -> io::Result<()> {
        let total = self.deleted().saturating_add(count);
        self.write(DELETED, &total.to_le_bytes())
    }

    /// Rewrites the whole slot, so the other preferences stay.
    fn write(&mut self, at: usize, bytes: &[u8]) -> io::Result<()> {
        let mut slot = self.slot;
        slot[at..at + bytes.len()].copy_from_slice(bytes);
        self.store.write_at(0, &slot)?;
        self.slot = slot;
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn each_preference_keeps_the_others() {
        let path = std::env::temp_dir().join(format!("sentei-settings-{}.sti", std::process::id()));
        let _ = std::fs::remove_file(&path);
        let mut s = Settings::open(&path).unwrap();
        assert_eq!((s.accent(), s.locked(), s.deleted()), (0, false, 0));
        s.set_accent(5).unwrap();
        s.set_locked(true).unwrap();
        s.add_deleted(300).unwrap();
        s.add_deleted(12).unwrap();
        let mut s = Settings::open(&path).unwrap();
        assert_eq!((s.accent(), s.locked(), s.deleted()), (5, true, 312));
        s.set_accent_rgb([10, 20, 30]).unwrap();
        s.add_deleted(u32::MAX).unwrap();
        let s = Settings::open(&path).unwrap();
        assert_eq!((s.accent(), s.accent_rgb()), (OWN_ACCENT, [10, 20, 30]));
        assert_eq!((s.locked(), s.deleted()), (true, u32::MAX));
        std::fs::remove_file(&path).unwrap();
    }
}
