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
    /// Position, in the photos given to `load`, of its first one.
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
