//! Real map pieces: Connaught Place in Delhi, cut from the open planet map of 24 December 2026.
use std::fs::File;
use yfgo_area::{cover, head, number, pieces, ranges, Shape, Source};

fn file() -> File {
    File::open(concat!(
        env!("CARGO_MANIFEST_DIR"),
        "/tests/files/cp.pmtiles"
    ))
    .unwrap()
}
fn square(x0: f64, y0: f64, x1: f64, y1: f64) -> Shape {
    vec![(x0, y0), (x1, y0), (x1, y1), (x0, y1)]
}

#[test]
fn pieces_have_the_numbers_of_the_standard() {
    assert_eq!(
        [
            number(0, 0, 0),
            number(1, 0, 0),
            number(1, 0, 1),
            number(1, 1, 1),
            number(1, 1, 0),
            number(2, 0, 0)
        ],
        [0, 1, 2, 3, 4, 5]
    );
    // From the PMTiles 3 text.
    assert_eq!(number(12, 3423, 1763), 19_078_479);
}

#[test]
fn a_smaller_shape_is_smaller() {
    let all = pieces(&mut file(), &square(77.205, 28.620, 77.235, 28.645), 15).unwrap();
    let part = pieces(&mut file(), &square(77.215, 28.630, 77.220, 28.635), 15).unwrap();
    assert!(
        part.bytes < all.bytes && !part.entries.is_empty(),
        "{} {}",
        part.bytes,
        all.bytes
    );
}

#[test]
fn a_triangle_takes_less_than_its_box() {
    let tri = cover(&vec![(77.0, 28.0), (78.0, 28.0), (77.0, 29.0)], (0, 15));
    let all = cover(&square(77.0, 28.0, 78.0, 29.0), (0, 15));
    let n = |l: &[std::ops::Range<u64>]| l.iter().map(|r| r.end - r.start).sum::<u64>();
    let share = n(&tri) as f64 / n(&all) as f64;
    assert!((0.48..0.56).contains(&share), "{share}");
}

#[test]
fn less_detail_weighs_less() {
    let s = square(77.205, 28.620, 77.235, 28.645);
    assert!(
        pieces(&mut file(), &s, 12).unwrap().bytes < pieces(&mut file(), &s, 15).unwrap().bytes
    );
}

#[test]
fn every_wanted_byte_is_in_a_range() {
    let mut f = file();
    let p = pieces(&mut f, &square(77.21, 28.625, 77.23, 28.64), 15).unwrap();
    let data = head(&mut f).unwrap().data;
    let r = ranges(&p.entries, data, 20_000, 16_000_000);
    assert!(p.entries.iter().all(|e| r
        .iter()
        .any(|r| r.start <= data + e.offset && r.end >= data + e.offset + e.length as u64)));
    assert!(r.len() < p.entries.len());
}

#[test]
fn a_piece_is_a_packed_map_tile() {
    let mut f = file();
    let p = pieces(&mut f, &square(77.215, 28.630, 77.220, 28.635), 15).unwrap();
    let data = head(&mut f).unwrap().data;
    let e = p.entries.last().unwrap();
    assert_eq!(&f.read(data + e.offset, 2).unwrap(), &[0x1f, 0x8b]);
}

#[test]
fn nonsense_is_an_error_and_no_crash() {
    struct Junk(Vec<u8>);
    impl Source for Junk {
        fn read(&mut self, from: u64, len: u64) -> std::io::Result<Vec<u8>> {
            self.0
                .get(from as usize..(from + len) as usize)
                .map(<[u8]>::to_vec)
                .ok_or_else(|| std::io::Error::other("past the end"))
        }
    }
    assert!(pieces(&mut Junk(vec![7; 4096]), &square(0.0, 0.0, 1.0, 1.0), 15).is_err());
    assert!(cover(&vec![(1.0, 1.0)], (0, 15)).is_empty());
}
