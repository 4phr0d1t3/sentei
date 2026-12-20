//! The Rust side of the iPhone app. Swift opens a [`Library`] on the app's
//! folder, hands it the photos `PhotoKit` has, and asks it what each screen
//! shows (months with their progress, the photos left to review, the ones
//! marked) and to save each decision. Swift does what Apple does best: the
//! screens, the photos themselves, the user's language and dates as words.
//!
//! The Swift side is generated from this crate: see `ios/build-rust.sh`.

mod error;
mod library;
mod model;

pub use error::LibraryError;
pub use library::Library;
pub use model::{Choice, Month, Photo, Prefs, Progress, Review};

uniffi::setup_scaffolding!();
