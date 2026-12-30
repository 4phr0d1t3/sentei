//! The gallery and the user's decisions about it.

use std::collections::{BTreeMap, HashMap};
use std::path::Path;
use std::sync::{Arc, Mutex, MutexGuard, PoisonError};

use chrono::{Datelike, Local, TimeZone};
use sentei_core::{Albums, Decision, Flag, Key, Marks, Pairs, Settings};

use crate::error::Result;
use crate::model::{Choice, Month, Photo, Prefs, Progress, Review};

/// The decisions and preferences, open, and the photos `load` was given.
#[derive(uniffi::Object)]
pub struct Library {
    state: Mutex<State>,
}

struct State {
    marks: Marks,
    settings: Settings,
    albums: Albums,
    pairs: Pairs,
    photos: Vec<Entry>,
    /// Where each photo is in `photos`.
    index: HashMap<Key, u32>,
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
                albums: Albums::open(dir.join("albums.sti"))?,
                pairs: Pairs::open(dir.join("pairs.sti"))?,
                photos: Vec::new(),
                index: HashMap::new(),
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
        s.index = (0u32..).zip(&s.photos).map(|(i, p)| (p.key, i)).collect();
    }

    /// The months with photos, newest first; the ones without a date last.
    /// Each one's cover is its first photo left to review, or its first.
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
            // The first one left to review: all before it are decided.
            if p.decision == Decision::Undecided && m.decided == m.total {
                m.cover = i;
            }
            m.total += 1;
            m.decided += u32::from(p.decision != Decision::Undecided);
        }
        months.into_values().rev().collect()
    }

    /// Positions of a month's photos still to review.
    pub fn pending(&self, year: i32, month: u32) -> Vec<u32> {
        self.month_photos(year, month, false)
    }

    /// Positions of a month's photos: those still to review, or all.
    pub fn month_photos(&self, year: i32, month: u32, all: bool) -> Vec<u32> {
        self.positions(|p| p.month == (year, month) && (all || p.decision == Decision::Undecided))
    }

    /// How far the review of these photos is (a collection or an album).
    /// Photos not in the gallery do not count.
    pub fn progress(&self, ids: Vec<String>) -> Progress {
        let s = self.lock();
        let mut progress = Progress {
            total: 0,
            decided: 0,
            cover: None,
        };
        let mut first = None;
        for (i, id) in (0u32..).zip(&ids) {
            let Some(&at) = s.index.get(&Key::of(id)) else {
                continue;
            };
            progress.total += 1;
            first.get_or_insert(i);
            if s.photos[at as usize].decision == Decision::Undecided {
                progress.cover.get_or_insert(i);
            } else {
                progress.decided += 1;
            }
        }
        progress.cover = progress.cover.or(first);
        progress
    }

    /// Positions of these photos, in the order given: those still to review,
    /// or all. Photos not in the gallery are left out.
    pub fn photos_of(&self, ids: Vec<String>, all: bool) -> Vec<u32> {
        let s = self.lock();
        ids.iter()
            .filter_map(|id| s.index.get(&Key::of(id)).copied())
            .filter(|&at| all || s.photos[at as usize].decision == Decision::Undecided)
            .collect()
    }

    /// What the user decided about a photo.
    pub fn choice(&self, id: String) -> Choice {
        self.lock().marks.get(Key::of(&id)).into()
    }

    /// What the user decided about each photo, in the order given.
    pub fn choices(&self, ids: Vec<String>) -> Vec<Choice> {
        let s = self.lock();
        ids.iter()
            .map(|id| s.marks.get(Key::of(id)).into())
            .collect()
    }

    /// Counts one more photo added to this album, now.
    ///
    /// # Errors
    /// I/O failures.
    pub fn album_used(&self, id: String) -> Result<()> {
        let now = chrono::Utc::now().timestamp();
        Ok(self.lock().albums.used(Key::of(&id), now)?)
    }

    /// The positions of these albums in the order to show them: the last
    /// used, then the most used, then the never used in the order given.
    pub fn album_order(&self, ids: Vec<String>) -> Vec<u32> {
        let keys: Vec<Key> = ids.iter().map(|id| Key::of(id)).collect();
        self.lock().albums.order(&keys)
    }

    /// Starts these photos' review again: the kept ones are to review once
    /// more; the marked ones stay marked. Answers how many changed.
    ///
    /// # Errors
    /// I/O failures; on error nothing changes.
    pub fn reset(&self, ids: Vec<String>) -> Result<u32> {
        let keys: Vec<Key> = ids.iter().map(|id| Key::of(id)).collect();
        self.reset_keys(keys)
    }

    /// The same for a month.
    ///
    /// # Errors
    /// I/O failures; on error nothing changes.
    pub fn reset_month(&self, year: i32, month: u32) -> Result<u32> {
        let keys = {
            let s = self.lock();
            s.photos
                .iter()
                .filter(|p| p.month == (year, month))
                .map(|p| p.key)
                .collect()
        };
        self.reset_keys(keys)
    }

    /// The same for every photo, also those no longer in the gallery.
    ///
    /// # Errors
    /// I/O failures; on error nothing changes.
    pub fn reset_all(&self) -> Result<u32> {
        let keys = self.lock().marks.with(Decision::Keep);
        self.reset_keys(keys)
    }

    /// Positions of the photos marked to delete.
    pub fn marked(&self) -> Vec<u32> {
        self.positions(|p| p.decision == Decision::Delete)
    }

    /// How many photos of the gallery are marked: cheap, for the tab's
    /// number after each decision.
    pub fn marked_count(&self) -> u32 {
        let s = self.lock();
        let count = s
            .photos
            .iter()
            .filter(|p| p.decision == Decision::Delete)
            .count();
        u32::try_from(count).unwrap_or(u32::MAX)
    }

    /// For each pair of photos ("earlier\nlater"), whether they were found
    /// alike: 0 never compared, 1 alike, 2 not.
    pub fn pairs(&self, pairs: Vec<String>) -> Vec<u8> {
        let s = self.lock();
        pairs
            .iter()
            .map(|p| match s.pairs.get(Key::of(p)) {
                None => 0,
                Some(true) => 1,
                Some(false) => 2,
            })
            .collect()
    }

    /// Saves pairs just compared, with one flush to disk.
    ///
    /// # Errors
    /// I/O failures.
    pub fn set_pairs(&self, pairs: Vec<String>, alike: Vec<bool>) -> Result<()> {
        let found: Vec<(Key, bool)> = pairs.iter().map(|p| Key::of(p)).zip(alike).collect();
        Ok(self.lock().pairs.set(&found)?)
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
        if let Some(&at) = s.index.get(&key) {
            s.photos[at as usize].decision = decision;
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

    pub fn prefs(&self) -> Prefs {
        let s = self.lock();
        let f = |flag| s.settings.flag(flag);
        let (last_year, last_month) = s.settings.last_month();
        Prefs {
            oldest_first: f(Flag::OldestFirst),
            pending_months: f(Flag::PendingMonths),
            hide_done: f(Flag::HideDone),
            show_decided: f(Flag::ShowDecided),
            keep_on_favorite: !f(Flag::NoKeepOnFavorite),
            keep_on_album: !f(Flag::NoKeepOnAlbum),
            album_sheet: f(Flag::AlbumSheet),
            hide_strip: f(Flag::HideStrip),
            decide_buttons: f(Flag::DecideButtons),
            last_year,
            last_month,
        }
    }

    /// Saves the yes-or-no preferences with one write; the month reviewed
    /// last with another, only if it changed.
    ///
    /// # Errors
    /// I/O failures.
    pub fn set_prefs(&self, prefs: Prefs) -> Result<()> {
        let mut s = self.lock();
        s.settings.set_flags(&[
            (Flag::OldestFirst, prefs.oldest_first),
            (Flag::PendingMonths, prefs.pending_months),
            (Flag::HideDone, prefs.hide_done),
            (Flag::ShowDecided, prefs.show_decided),
            (Flag::NoKeepOnFavorite, !prefs.keep_on_favorite),
            (Flag::NoKeepOnAlbum, !prefs.keep_on_album),
            (Flag::AlbumSheet, prefs.album_sheet),
            (Flag::HideStrip, prefs.hide_strip),
            (Flag::DecideButtons, prefs.decide_buttons),
        ])?;
        if s.settings.last_month() != (prefs.last_year, prefs.last_month) {
            s.settings
                .set_last_month(prefs.last_year, prefs.last_month)?;
        }
        Ok(())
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

    /// Forgets the kept ones of these photos, with one flush to disk.
    fn reset_keys(&self, keys: Vec<Key>) -> Result<u32> {
        let mut s = self.lock();
        let kept: Vec<Key> = keys
            .into_iter()
            .filter(|k| s.marks.get(*k) == Decision::Keep)
            .collect();
        let count = s.marks.forget(&kept)?;
        for key in &kept {
            if let Some(&at) = s.index.get(key) {
                s.photos[at as usize].decision = Decision::Undecided;
            }
        }
        Ok(u32::try_from(count).unwrap_or(u32::MAX))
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
