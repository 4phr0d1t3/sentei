//! The values that cross to Swift.

use sentei_core::Decision;

/// A photo or video of the system's library.
#[derive(Debug, Clone, uniffi::Record)]
pub struct Photo {
    /// `PHAsset.localIdentifier`.
    pub id: String,
    /// When it was taken, as a Unix time; `None` if the system has no date.
    pub taken: Option<i64>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum Choice {
    Undecided,
    Keep,
    Delete,
}

impl From<Decision> for Choice {
    fn from(d: Decision) -> Self {
        match d {
            Decision::Undecided => Self::Undecided,
            Decision::Keep => Self::Keep,
            Decision::Delete => Self::Delete,
        }
    }
}

impl From<Choice> for Decision {
    fn from(c: Choice) -> Self {
        match c {
            Choice::Undecided => Self::Undecided,
            Choice::Keep => Self::Keep,
            Choice::Delete => Self::Delete,
        }
    }
}

/// A month of the gallery and how far its review is.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Record)]
pub struct Month {
    /// Year 0 and month 0: the photos without a date.
    pub year: i32,
    pub month: u32,
    pub total: u32,
    /// Kept or marked to delete.
    pub decided: u32,
    /// Position, in the photos given to `load`, of its first one left to
    /// review, or of its first one when all are decided.
    pub cover: u32,
}

/// The whole gallery.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Record)]
pub struct Review {
    pub total: u32,
    pub decided: u32,
    /// Deleted with the app so far.
    pub deleted: u32,
}

/// How far the review of some photos is: a collection or an album.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Record)]
pub struct Progress {
    /// Of the ones given, those in the gallery.
    pub total: u32,
    pub decided: u32,
    /// Index, in the ones given, of the first left to review (or of the
    /// first in the gallery, when all are decided): its cover. `None` when
    /// none is in the gallery.
    pub cover: Option<u32>,
}

/// The yes-or-no preferences, and the month reviewed last. Plain fields: one
/// record that Swift reads and gives back whole.
#[allow(clippy::struct_excessive_bools)]
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Record)]
pub struct Prefs {
    pub oldest_first: bool,
    pub pending_months: bool,
    pub hide_done: bool,
    pub show_decided: bool,
    pub keep_on_favorite: bool,
    pub keep_on_album: bool,
    pub album_sheet: bool,
    pub hide_strip: bool,
    /// The deck also has buttons to keep and to mark, besides swiping.
    pub decide_buttons: bool,
    /// The month reviewed last; year 0 and month 0 none (or the photos
    /// without a date).
    pub last_year: i32,
    pub last_month: u32,
}
