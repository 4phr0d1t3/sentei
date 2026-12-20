//! `cargo bench -p sentei-core`

use std::hint::black_box;

use criterion::{Criterion, criterion_group, criterion_main};
use sentei_core::{Decision, Key, Marks};

const ID: &str = "B84E8479-475C-4727-A4A4-B77AA9980897/L0/001";

fn marks(c: &mut Criterion) {
    let path = std::env::temp_dir().join(format!("sentei-bench-{}.sti", std::process::id()));
    let _ = std::fs::remove_file(&path);

    // A big gallery, all of it reviewed.
    let mut bytes = Vec::from(*b"SENM\x01\x00\x20\x00");
    for i in 0..50_000u32 {
        bytes.extend_from_slice(&Key::of(&i.to_string()).0);
        bytes.push(1);
        bytes.extend_from_slice(&[0; 15]);
    }
    std::fs::write(&path, bytes).unwrap();

    c.bench_function("open 50k decisions", |b| {
        b.iter(|| black_box(Marks::open(&path).unwrap()));
    });

    let mut m = Marks::open(&path).unwrap();
    let key = Key::of(ID);
    c.bench_function("decide and undo (with disk flush)", |b| {
        b.iter(|| {
            m.set(black_box(key), Decision::Delete).unwrap();
            m.set(black_box(key), Decision::Undecided).unwrap();
        });
    });
    c.bench_function("key of an identifier", |b| {
        b.iter(|| Key::of(black_box(ID)));
    });

    drop(m);
    let _ = std::fs::remove_file(&path);
}

criterion_group!(benches, marks);
criterion_main!(benches);
