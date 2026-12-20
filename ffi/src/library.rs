//! The gallery and the user's decisions about it.

use std::collections::BTreeMap;
use std::path::Path;
use std::sync::{Arc, Mutex, MutexGuard, PoisonError};

use chrono::{Datelike, Local, TimeZone};
use sentei_core::{Decision, Key, Marks, Settings};

use crate::error::Result;
use crate::model::{Choice, Month, Photo, Review};

/// The decisions and preferences, open, and the photos `load` was given.
#[derive(uniffi::Object)]
pub struct Library {
    state: Mutex<State>,
}

struct State {
    marks: Marks,
    settings: Settings,
    photos: Vec<Entry>,
}

/// A photo of the gallery. The decision is here too, so going through the
/// whole gallery does not look each one up.
struct Entry {
    key: Key,
    month: YearMonth,
    decision: Decision,
}

/// Year and month; (0, 0) without a date, which also sorts last when the
/// newest go first.
type YearMonth = (i32, u32);

#[allow(clippy::needless_pass_by_value)] // UniFFI hands every argument over owned.
#[uniffi::export]
impl Library {
    /// Opens the data in `dir`, creating it on first launch.
    ///
    /// # Errors
    /// I/O failures, or files that are not the app's or of this version.
    #[uniffi::constructor]
    pub fn open(dir: String) -> Result<Arc<Self>> {
        let dir = Path::new(&dir);
        std::fs::create_dir_all(dir)?;
        Ok(Arc::new(Self {
            state: Mutex::new(State {
                marks: Marks::open(dir.join("marks.sti"))?,
                settings: Settings::open(dir.join("settings.sti"))?,
                photos: Vec::new(),
            }),
        }))
    }

    /// Takes the gallery as it is now, in the order the screens show it.
    /// Every position below is a position in this list.
    pub fn load(&self, photos: Vec<Photo>) {
        let mut s = self.lock();
        s.photos = photos
            .into_iter()
            .map(|p| {
                let key = Key::of(&p.id);
                Entry {
                    key,
                    month: p.taken.map_or((0, 0), year_month),
                    decision: s.marks.get(key),
                }
            })
            .collect();
    }

    /// The months with photos, newest first; the ones without a date last.
    pub fn months(&self) -> Vec<Month> {
        let mut months: BTreeMap<YearMonth, Month> = BTreeMap::new();
        for (i, p) in (0u32..).zip(&self.lock().photos) {
            let m = months.entry(p.month).or_insert(Month {
                year: p.month.0,
                month: p.month.1,
                total: 0,
                decided: 0,
                cover: i,
            });
            m.total += 1;
            m.decided += u32::from(p.decision != Decision::Undecided);
        }
        months.into_values().rev().collect()
    }

    /// Positions of a month's photos still to review.
    pub fn pending(&self, year: i32, month: u32) -> Vec<u32> {
        self.positions(|p| p.month == (year, month) && p.decision == Decision::Undecided)
    }

    /// Positions of the photos marked to delete.
    pub fn marked(&self) -> Vec<u32> {
        self.positions(|p| p.decision == Decision::Delete)
    }

    /// Saves what the user decided about a photo; `Undecided` undoes it.
    ///
    /// # Errors
    /// I/O failures; on error nothing changes.
    pub fn decide(&self, id: String, choice: Choice) -> Result<()> {
        let key = Key::of(&id);
        let decision = choice.into();
        let mut s = self.lock();
        s.marks.set(key, decision)?;
        if let Some(p) = s.photos.iter_mut().find(|p| p.key == key) {
            p.decision = decision;
        }
        Ok(())
    }

    /// The system deleted these photos: their decisions go, and they count
    /// in the total.
    ///
    /// # Errors
    /// I/O failures.
    pub fn deleted(&self, ids: Vec<String>) -> Result<()> {
        let keys: Vec<Key> = ids.iter().map(|id| Key::of(id)).collect();
        let mut s = self.lock();
        let count = s.marks.forget(&keys)?;
        s.settings
            .add_deleted(u32::try_from(count).unwrap_or(u32::MAX))?;
        Ok(())
    }

    pub fn review(&self) -> Review {
        let s = self.lock();
        let count = |n: usize| u32::try_from(n).unwrap_or(u32::MAX);
        Review {
            total: count(s.photos.len()),
            decided: count(
                s.photos
                    .iter()
                    .filter(|p| p.decision != Decision::Undecided)
                    .count(),
            ),
            deleted: s.settings.deleted(),
        }
    }

    /// The app's color: 0 the system's, `n` the app's `n - 1`, 255 the
    /// user's own.
    pub fn accent(&self) -> u8 {
        self.lock().settings.accent()
    }

    /// The user's own accent color, red, green and blue.
    pub fn accent_rgb(&self) -> Vec<u8> {
        self.lock().settings.accent_rgb().to_vec()
    }

    /// # Errors
    /// I/O failures.
    pub fn set_accent(&self, accent: u8) -> Result<()> {
        Ok(self.lock().settings.set_accent(accent)?)
    }

    /// Makes the user's own color the accent.
    ///
    /// # Errors
    /// I/O failures.
    pub fn set_accent_rgb(&self, red: u8, green: u8, blue: u8) -> Result<()> {
        Ok(self.lock().settings.set_accent_rgb([red, green, blue])?)
    }

    /// Whether the app asks for Face ID, Touch ID or the passcode.
    pub fn locked(&self) -> bool {
        self.lock().settings.locked()
    }

    /// # Errors
    /// I/O failures.
    pub fn set_locked(&self, locked: bool) -> Result<()> {
        Ok(self.lock().settings.set_locked(locked)?)
    }
}

impl Library {
    /// A panic while locked cannot leave a half-made change: the files are
    /// written first, and memory after.
    fn lock(&self) -> MutexGuard<'_, State> {
        self.state.lock().unwrap_or_else(PoisonError::into_inner)
    }

    fn positions(&self, wanted: impl Fn(&Entry) -> bool) -> Vec<u32> {
        (0u32..)
            .zip(&self.lock().photos)
            .filter(|(_, p)| wanted(p))
            .map(|(i, _)| i)
            .collect()
    }
}

/// The month of a Unix time, in local time.
fn year_month(timestamp: i64) -> YearMonth {
    Local
        .timestamp_opt(timestamp, 0)
        .earliest()
        .map_or((0, 0), |t| (t.year(), t.month()))
}
