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
//! | 9..16 | flags      | u8 each, 1 on: see [`Flag`]                       |
//! | 16..20| last year  | i32, of the month reviewed last (0 none)          |
//! | 20    | last month | u8, 1 to 12 (0 the photos without a date)         |
//! | 21    | flag       | u8, 1 on: [`Flag::HideStrip`]                     |
//! | 22    | flag       | u8, 1 on: [`Flag::DecideButtons`]                 |
//! | 23..32| reserved   | zero                                              |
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
const LAST_YEAR: usize = 16;
const LAST_MONTH: usize = 20;

/// The yes-or-no preferences, each in its own byte; 0, their default, is
/// what the app did before they existed.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Flag {
    /// The months oldest first.
    OldestFirst = 9,
    /// Only the months with photos left to review.
    PendingMonths = 10,
    /// Collections and albums already reviewed are not listed.
    HideDone = 11,
    /// The deck also shows the photos already decided, to review them again.
    ShowDecided = 12,
    /// Making a photo a favorite does not keep it.
    NoKeepOnFavorite = 13,
    /// Adding a photo to an album does not keep it.
    NoKeepOnAlbum = 14,
    /// The albums open in a sheet, not in a row under the photo.
    AlbumSheet = 15,
    /// The deck's strip of photos is hidden.
    HideStrip = 21,
    /// The deck also has buttons to keep and to mark.
    DecideButtons = 22,
}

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

    #[must_use]
    pub fn flag(&self, flag: Flag) -> bool {
        self.slot[flag as usize] == 1
    }

    /// Sets many flags with one write.
    ///
    /// # Errors
    /// I/O failures; on error nothing changes in memory.
    pub fn set_flags(&mut self, flags: &[(Flag, bool)]) -> io::Result<()> {
        let mut slot = self.slot;
        for (flag, on) in flags {
            slot[*flag as usize] = u8::from(*on);
        }
        self.store.write_at(0, &slot)?;
        self.slot = slot;
        Ok(())
    }

    /// The month reviewed last, as year and month; (0, 0) none, or the
    /// photos without a date.
    #[must_use]
    pub fn last_month(&self) -> (i32, u32) {
        let mut year = [0; 4];
        year.copy_from_slice(&self.slot[LAST_YEAR..LAST_YEAR + 4]);
        (i32::from_le_bytes(year), u32::from(self.slot[LAST_MONTH]))
    }

    /// # Errors
    /// I/O failures; on error nothing changes in memory.
    pub fn set_last_month(&mut self, year: i32, month: u32) -> io::Result<()> {
        let mut bytes = [0; 5];
        bytes[..4].copy_from_slice(&year.to_le_bytes());
        bytes[4] = u8::try_from(month).unwrap_or(0);
        self.write(LAST_YEAR, &bytes)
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
        assert!(!s.flag(Flag::OldestFirst));
        assert_eq!(s.last_month(), (0, 0));
        let mut s = s;
        s.set_flags(&[
            (Flag::OldestFirst, true),
            (Flag::AlbumSheet, true),
            (Flag::HideStrip, true),
            (Flag::DecideButtons, true),
        ])
        .unwrap();
        s.set_last_month(2026, 12).unwrap();
        let s = Settings::open(&path).unwrap();
        assert!(s.flag(Flag::OldestFirst) && s.flag(Flag::AlbumSheet) && s.flag(Flag::HideStrip));
        assert!(s.flag(Flag::DecideButtons) && !s.flag(Flag::HideDone));
        assert_eq!(
            (s.last_month(), s.deleted(), s.locked()),
            ((2026, 12), u32::MAX, true)
        );
        std::fs::remove_file(&path).unwrap();
    }
}
