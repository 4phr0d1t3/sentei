//! What can go wrong, as Swift sees it: a Swift `Error`.

use std::io;

#[derive(Debug, PartialEq, Eq, uniffi::Error)]
pub enum LibraryError {
    /// Reading or writing the files failed.
    Io { message: String },
}

impl std::fmt::Display for LibraryError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::Io { message } => write!(f, "could not save: {message}"),
        }
    }
}

impl std::error::Error for LibraryError {}

impl From<io::Error> for LibraryError {
    fn from(e: io::Error) -> Self {
        Self::Io {
            message: e.to_string(),
        }
    }
}

pub(crate) type Result<T> = std::result::Result<T, LibraryError>;
