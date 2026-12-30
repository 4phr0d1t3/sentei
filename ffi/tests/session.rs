//! A whole use of the app, with the API Swift sees.

use chrono::{Local, TimeZone};
use sentei_ffi::{Choice, Library, Photo, Progress, Review};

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
    // The cover is the first one left to review.
    assert_eq!(lib.months()[0].cover, 1);
    lib.decide("dec-1".to_owned(), Choice::Keep).unwrap();
    // All decided: the first one again.
    assert_eq!(lib.months()[0].cover, 0);
    lib.decide("nov".to_owned(), Choice::Delete).unwrap();
    assert!(lib.pending(2026, 12).is_empty());
    assert_eq!(lib.months()[0].decided, 2);
    assert_eq!(lib.marked(), [0, 2]);
    assert_eq!(lib.marked_count(), 2);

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

#[test]
fn collections_resets_and_prefs() {
    let dir = std::env::temp_dir().join(format!("sentei-sets-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&dir);
    let path = dir.to_str().unwrap().to_owned();
    let lib = Library::open(path.clone()).unwrap();
    lib.load(vec![
        photo("a", 2026, 12, 18),
        photo("b", 2026, 12, 1),
        photo("c", 2026, 11, 30),
    ]);
    let ids = |list: &[&str]| list.iter().map(|s| (*s).to_owned()).collect::<Vec<_>>();

    // An album with one photo the gallery no longer has.
    let album = ids(&["gone", "c", "a"]);
    assert_eq!(
        lib.progress(album.clone()),
        Progress {
            total: 2,
            decided: 0,
            cover: Some(1)
        }
    );
    lib.decide("c".to_owned(), Choice::Keep).unwrap();
    lib.decide("a".to_owned(), Choice::Delete).unwrap();
    assert_eq!(
        lib.progress(album.clone()),
        Progress {
            total: 2,
            decided: 2,
            cover: Some(1)
        }
    );
    assert!(lib.photos_of(album.clone(), false).is_empty());
    assert_eq!(lib.photos_of(album.clone(), true), [2, 0]);
    assert_eq!(lib.month_photos(2026, 12, true), [0, 1]);
    assert_eq!(lib.choice("c".to_owned()), Choice::Keep);
    assert_eq!(
        lib.choices(vec!["a".to_owned(), "c".to_owned(), "z".to_owned()]),
        [Choice::Delete, Choice::Keep, Choice::Undecided]
    );

    // Starting again: the kept one is to review; the marked one stays.
    assert_eq!(lib.reset(album).unwrap(), 1);
    assert_eq!(lib.choice("c".to_owned()), Choice::Undecided);
    assert_eq!(lib.marked(), [0]);
    lib.decide("b".to_owned(), Choice::Keep).unwrap();
    assert_eq!(lib.reset_month(2026, 12).unwrap(), 1);
    assert_eq!(lib.pending(2026, 12), [1]);
    lib.decide("b".to_owned(), Choice::Keep).unwrap();
    lib.decide("c".to_owned(), Choice::Keep).unwrap();
    assert_eq!(lib.reset_all().unwrap(), 2);
    assert_eq!(lib.review().decided, 1);

    // Albums: the last used first, then the most used, then the rest.
    let albums = || vec!["x".to_owned(), "y".to_owned(), "z".to_owned()];
    assert_eq!(lib.album_order(albums()), [0, 1, 2]);
    lib.album_used("y".to_owned()).unwrap();
    lib.album_used("y".to_owned()).unwrap();
    lib.album_used("z".to_owned()).unwrap();
    assert_eq!(lib.album_order(albums()), [2, 1, 0]);

    // Pairs compared for similar photos.
    let pairs = || vec!["a\nb".to_owned(), "b\nc".to_owned(), "c\nd".to_owned()];
    assert_eq!(lib.pairs(pairs()), [0, 0, 0]);
    lib.set_pairs(pairs()[..2].to_vec(), vec![true, false])
        .unwrap();
    assert_eq!(lib.pairs(pairs()), [1, 2, 0]);

    // Preferences: the defaults, then saved.
    let mut prefs = lib.prefs();
    assert!(prefs.keep_on_favorite && prefs.keep_on_album && !prefs.oldest_first);
    prefs.oldest_first = true;
    prefs.keep_on_album = false;
    prefs.hide_strip = true;
    prefs.decide_buttons = true;
    prefs.last_year = 2026;
    prefs.last_month = 11;
    lib.set_prefs(prefs).unwrap();
    drop(lib);
    assert_eq!(Library::open(path).unwrap().prefs(), prefs);
    std::fs::remove_dir_all(&dir).unwrap();
}
