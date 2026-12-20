//! Sentei core: what the user decided about each photo, and its storage. No
//! UI and no runtime dependencies, so it can be reused with any interface or
//! platform. The photos themselves stay in the system's library.

pub mod albums;
pub mod key;
pub mod marks;
pub mod pairs;
pub mod settings;
mod store;

pub use albums::Albums;
pub use key::Key;
pub use marks::{Decision, Marks};
pub use pairs::Pairs;
pub use settings::{Flag, Settings};
