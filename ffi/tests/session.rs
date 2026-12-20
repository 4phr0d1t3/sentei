//! A whole use of the app, with the API Swift sees.

use chrono::{Local, TimeZone};
use sentei_ffi::{Choice, Library, Photo, Review};

fn photo(id: &str, year: i32, month: u32, day: u32) -> Photo {
    let taken = Local
        .with_ymd_and_hms(year, month, day, 12, 0, 0)
        .earliest()
        .unwrap();
    Photo {
        id: id.to_owned(),
        taken: Some(taken.timestamp()),
    }
}

#[test]
fn review_undo_delete_and_reopen() {
    let dir = std::env::temp_dir().join(format!("sentei-session-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&dir);
    let path = dir.to_str().unwrap().to_owned();

    let undated = Photo {
        id: "undated".to_owned(),
        taken: None,
    };
    let gallery = vec![
        photo("dec-2", 2026, 12, 18),
        photo("dec-1", 2026, 12, 1),
        photo("nov", 2026, 11, 30),
        photo("old", 2025, 12, 5),
        undated.clone(),
    ];
    let lib = Library::open(path.clone()).unwrap();
    lib.load(gallery.clone());

    // Newest first, undated last, each with its first photo.
    let months = lib.months();
    let shown: Vec<_> = months
        .iter()
        .map(|m| (m.year, m.month, m.total, m.cover))
        .collect();
    assert_eq!(
        shown,
        [
            (2026, 12, 2, 0),
            (2026, 11, 1, 2),
            (2025, 12, 1, 3),
            (0, 0, 1, 4)
        ]
    );
    assert_eq!(lib.pending(2026, 12), [0, 1]);

    lib.decide("dec-2".to_owned(), Choice::Delete).unwrap();
    lib.decide("dec-1".to_owned(), Choice::Keep).unwrap();
    lib.decide("nov".to_owned(), Choice::Delete).unwrap();
    assert!(lib.pending(2026, 12).is_empty());
    assert_eq!(lib.months()[0].decided, 2);
    assert_eq!(lib.marked(), [0, 2]);

    // Undo.
    lib.decide("nov".to_owned(), Choice::Undecided).unwrap();
    assert_eq!(lib.pending(2026, 11), [2]);
    assert_eq!(lib.marked(), [0]);

    // The app closes and opens: the decisions are there.
    drop(lib);
    let lib = Library::open(path).unwrap();
    lib.load(gallery);
    assert_eq!(lib.marked(), [0]);

    // iOS deleted the marked one; the gallery comes without it.
    lib.deleted(vec!["dec-2".to_owned()]).unwrap();
    lib.load(vec![photo("dec-1", 2026, 12, 1), undated]);
    assert!(lib.marked().is_empty());
    assert_eq!(
        lib.review(),
        Review {
            total: 2,
            decided: 1,
            deleted: 1
        }
    );
    std::fs::remove_dir_all(&dir).unwrap();
}
