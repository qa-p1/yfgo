//! A piece of a city as a solid thing for a 3D printer: STL, which every program knows, and 3MF, which knows its size.
//!
//! The ground is one closed solid with the heights on top, and each building stands in it with its feet, so nothing falls
//! off. Every solid is closed and its sides look outwards, which is what a printer needs.
use crate::files::zip;
use crate::heights::Ground;
use crate::sky::Building;
use crate::{Bounds, Error, Point, Result, EARTH};
use i_overlay::core::fill_rule::FillRule;
use i_overlay::float::simplify::SimplifyShape;
use std::fmt::Write;

/// How the model shall be.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Wish {
    /// The longer side in millimetres.
    pub side: f64,
    /// The plate under the lowest ground, in millimetres.
    pub plate: f64,
    /// Heights are so many times as high as they are. 1 is real, and 1.5 looks better for a flat town.
    pub higher: f64,
}

impl Default for Wish {
    fn default() -> Self {
        Self {
            side: 150.0,
            plate: 2.0,
            higher: 1.0,
        }
    }
}

/// Closed solids: corners in millimetres, and triangles that turn to the left when they are seen from outside.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Solid {
    pub corners: Vec<[f32; 3]>,
    pub sides: Vec<[u32; 3]>,
}

/// Squares of the ground along the longer side.
const FINE: usize = 160;
/// Feet of the buildings in the ground, in millimetres.
const FEET: f64 = 0.6;
/// Walls thinner than this cannot be printed, in millimetres.
const THIN: f64 = 0.4;

impl Solid {
    fn corner(&mut self, p: [f64; 3]) -> u32 {
        self.corners.push([p[0] as f32, p[1] as f32, p[2] as f32]);
        self.corners.len() as u32 - 1
    }

    /// A ring with holes, from one height to another.
    fn wall(&mut self, rings: &[Vec<[f64; 2]>], low: f64, high: f64) {
        let flat: Vec<[f64; 2]> = rings.iter().flatten().copied().collect();
        let mut holes: Vec<u32> = vec![];
        let mut n = 0u32;
        for r in rings {
            if n > 0 {
                holes.push(n);
            }
            n += r.len() as u32;
        }
        let mut top: Vec<u32> = vec![];
        earcut::Earcut::new().earcut(flat.iter().copied(), &holes, &mut top);
        if top.is_empty() {
            return;
        }
        let from = self.corners.len() as u32;
        flat.iter().for_each(|p| {
            self.corner([p[0], p[1], low]);
        });
        flat.iter().for_each(|p| {
            self.corner([p[0], p[1], high]);
        });
        for t in top.as_chunks::<3>().0 {
            let at = |i: u32| flat[i as usize];
            let (a, b, c) = (at(t[0]), at(t[1]), at(t[2]));
            let left = (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0]) > 0.0;
            let (x, y, z) = if left { (t[0], t[1], t[2]) } else { (t[0], t[2], t[1]) };
            self.sides.push([from + n + x, from + n + y, from + n + z]);
            self.sides.push([from + x, from + z, from + y]);
        }
        let mut start = 0u32;
        for r in rings {
            let m = r.len() as u32;
            for i in 0..m {
                let (a, b) = (from + start + i, from + start + (i + 1) % m);
                self.sides.push([a, b, b + n]);
                self.sides.push([a, b + n, a + n]);
            }
            start += m;
        }
    }
}

/// Makes the model of a box on the map. `ground` may know nothing: then it is flat.
pub fn city(b: Bounds, buildings: &[Building], ground: &dyn Ground, wish: Wish) -> Result<Solid> {
    let middle = b.middle();
    let k = (EARTH.to_radians() * middle.1.to_radians().cos(), EARTH.to_radians());
    let wide = crate::lon(b.east - b.west).abs() * k.0;
    let high = (b.north - b.south) * k.1;
    let long = wide.max(high);
    if !(20.0..=50_000.0).contains(&long) || wide <= 0.0 || high <= 0.0 {
        return Err(Error::Nothing("the piece must be between 20 m and 50 km".into()));
    }
    let scale = wish.side.clamp(20.0, 2000.0) / long;
    let plate = wish.plate.clamp(0.8, 50.0);
    let up = scale * wish.higher.clamp(0.5, 10.0);
    let flat = |p: Point| [crate::lon(p.0 - b.west) * k.0 * scale, (p.1 - b.south) * k.1 * scale];
    let (w, h) = (wide * scale, high * scale);
    // The ground.
    let step = long * scale / FINE as f64;
    let (nx, ny) = (
        (w / step).round().max(1.0) as usize,
        (h / step).round().max(1.0) as usize,
    );
    let mut grid = vec![0f64; (nx + 1) * (ny + 1)];
    for j in 0..=ny {
        for i in 0..=nx {
            let p = (
                b.west + i as f64 / nx as f64 * wide / k.0,
                b.south + j as f64 / ny as f64 * high / k.1,
            );
            grid[j * (nx + 1) + i] = ground.at(p).map_or(f64::NAN, |h| h as f64);
        }
    }
    let low = grid.iter().copied().filter(|h| h.is_finite()).fold(f64::MAX, f64::min);
    let low = if low == f64::MAX { 0.0 } else { low };
    let level = |h: f64| plate + if h.is_finite() { (h - low) * up } else { 0.0 };
    let mut s = Solid::default();
    let top = |i: usize, j: usize| (j * (nx + 1) + i) as u32;
    let under = ((nx + 1) * (ny + 1)) as u32;
    for z in [true, false] {
        for j in 0..=ny {
            for i in 0..=nx {
                let v = if z { level(grid[j * (nx + 1) + i]) } else { 0.0 };
                s.corner([i as f64 / nx as f64 * w, j as f64 / ny as f64 * h, v]);
            }
        }
    }
    for j in 0..ny {
        for i in 0..nx {
            let (a, b, c, d) = (top(i, j), top(i + 1, j), top(i + 1, j + 1), top(i, j + 1));
            s.sides.extend([[a, b, c], [a, c, d]]);
            s.sides
                .extend([[under + a, under + c, under + b], [under + a, under + d, under + c]]);
        }
    }
    let mut edge: Vec<u32> = (0..nx).map(|i| top(i, 0)).collect();
    edge.extend((0..ny).map(|j| top(nx, j)));
    edge.extend((1..=nx).rev().map(|i| top(i, ny)));
    edge.extend((1..=ny).rev().map(|j| top(0, j)));
    for (i, &a) in edge.iter().enumerate() {
        let b = edge[(i + 1) % edge.len()];
        s.sides.extend([[under + a, under + b, b], [under + a, b, a]]);
    }
    // The buildings.
    let ground_at = |p: [f64; 2]| {
        let (x, y) = (
            (p[0] / w * nx as f64).clamp(0.0, nx as f64),
            (p[1] / h * ny as f64).clamp(0.0, ny as f64),
        );
        let (i, j) = ((x as usize).min(nx - 1), (y as usize).min(ny - 1));
        let (u, v) = (x - i as f64, y - j as f64);
        let at = |i: usize, j: usize| level(grid[j * (nx + 1) + i]);
        (at(i, j) * (1.0 - u) + at(i + 1, j) * u) * (1.0 - v) + (at(i, j + 1) * (1.0 - u) + at(i + 1, j + 1) * u) * v
    };
    for x in buildings {
        let good = x.height.is_finite() && x.base.is_finite() && x.height > x.base.max(0.0);
        if !good || x.ring.len() < 3 || x.ring.iter().any(|p| !p.0.is_finite() || !p.1.is_finite()) {
            continue;
        }
        let ring: Vec<[f64; 2]> = x.ring.iter().map(|p| flat(*p)).collect();
        if ring
            .iter()
            .any(|p| p[0].abs() > 4.0 * w + 100.0 || p[1].abs() > 4.0 * h + 100.0)
        {
            continue;
        }
        // Cut at the edge of the plate, and lines that cross themselves become clean rings.
        let cut = clip(&ring, w, h);
        if cut.len() < 3 {
            continue;
        }
        let shapes: Vec<Vec<Vec<[f64; 2]>>> = cut.simplify_shape(FillRule::NonZero);
        for rings in shapes {
            let rings: Vec<Vec<[f64; 2]>> = rings
                .into_iter()
                .map(|r| {
                    let mut r: Vec<[f64; 2]> = r
                        .into_iter()
                        // To a hundredth of a millimetre, so that no two corners are nearly one.
                        .map(|p| [(p[0] * 100.0).round() / 100.0, (p[1] * 100.0).round() / 100.0])
                        .collect();
                    r.dedup();
                    while r.len() > 1 && r.first() == r.last() {
                        r.pop();
                    }
                    r
                })
                .collect();
            let Some(outer) = rings.first() else { continue };
            let size = |i: usize| {
                let (a, b) = outer
                    .iter()
                    .fold((f64::MAX, f64::MIN), |m, p| (m.0.min(p[i]), m.1.max(p[i])));
                b - a
            };
            if rings.iter().any(|r| r.len() < 3) || size(0).max(size(1)) < THIN {
                continue;
            }
            let feet = outer.iter().map(|p| ground_at(*p)).fold(f64::MAX, f64::min);
            let from = if x.base > 0.0 {
                feet + x.base * up
            } else {
                (feet - FEET).max(0.2)
            };
            let to = feet + x.height * up;
            if to - from > 0.05 {
                s.wall(&rings, from, to);
            }
        }
    }
    Ok(s)
}

fn clip(r: &[[f64; 2]], w: f64, h: f64) -> Vec<[f64; 2]> {
    let b = Bounds {
        west: 0.0,
        south: 0.0,
        east: w,
        north: h,
    };
    let l: Vec<Point> = r.iter().map(|p| (p[0], p[1])).collect();
    crate::geo::clip_ring(&l, &b).into_iter().map(|p| [p.0, p.1]).collect()
}

/// STL in its packed form.
pub fn stl(s: &Solid) -> Vec<u8> {
    let mut b = vec![0u8; 80];
    b[..29].copy_from_slice(b"yfgo, map (c) OpenStreetMap  ");
    b.extend((s.sides.len() as u32).to_le_bytes());
    for t in &s.sides {
        let p: Vec<[f32; 3]> = t.iter().map(|i| s.corners[*i as usize]).collect();
        let d = |a: usize, i: usize| p[a][i] - p[0][i];
        let n = [
            d(1, 1) * d(2, 2) - d(1, 2) * d(2, 1),
            d(1, 2) * d(2, 0) - d(1, 0) * d(2, 2),
            d(1, 0) * d(2, 1) - d(1, 1) * d(2, 0),
        ];
        let long = (n[0] * n[0] + n[1] * n[1] + n[2] * n[2]).sqrt().max(1e-12);
        n.iter().for_each(|v| b.extend((v / long).to_le_bytes()));
        p.iter().flatten().for_each(|v| b.extend(v.to_le_bytes()));
        b.extend([0, 0]);
    }
    b
}

/// 3MF, a packed XML file that slicers open with the right size.
pub fn three_mf(s: &Solid, name: &str) -> Result<Vec<u8>> {
    let mut m = String::with_capacity(s.corners.len() * 48 + s.sides.len() * 48);
    m.push_str("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<model unit=\"millimeter\" xml:lang=\"en-US\" xmlns=\"http://schemas.microsoft.com/3dmanufacturing/core/2015/02\">\n");
    let _ = writeln!(
        m,
        "<metadata name=\"Title\">{}</metadata>",
        crate::files::xml::safe(name)
    );
    m.push_str("<metadata name=\"Copyright\">Map data from OpenStreetMap, ODbL</metadata>\n<metadata name=\"Application\">yfgo</metadata>\n<resources><object id=\"1\" type=\"model\"><mesh><vertices>\n");
    for c in &s.corners {
        let _ = writeln!(m, "<vertex x=\"{:.3}\" y=\"{:.3}\" z=\"{:.3}\"/>", c[0], c[1], c[2]);
    }
    m.push_str("</vertices><triangles>\n");
    for t in &s.sides {
        let _ = writeln!(m, "<triangle v1=\"{}\" v2=\"{}\" v3=\"{}\"/>", t[0], t[1], t[2]);
    }
    m.push_str("</triangles></mesh></object></resources>\n<build><item objectid=\"1\"/></build>\n</model>\n");
    let kinds = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"model\" ContentType=\"application/vnd.ms-package.3dmanufacturing-3dmodel+xml\"/></Types>";
    let links = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Target=\"/3D/3dmodel.model\" Id=\"rel0\" Type=\"http://schemas.microsoft.com/3dmanufacturing/2013/01/3dmodel\"/></Relationships>";
    zip::write(&[
        ("[Content_Types].xml", kinds.into()),
        ("_rels/.rels", links.into()),
        ("3D/3dmodel.model", m.into_bytes()),
    ])
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::heights::tests::Rule;
    use crate::testing::{file, Dice};
    use std::collections::HashMap;

    /// Closed: at every edge two sides meet, one in each direction. Outwards: what is inside is more than nothing.
    fn check(s: &Solid) -> f64 {
        let mut edges: HashMap<(u32, u32), i32> = HashMap::new();
        for t in &s.sides {
            assert!(t[0] != t[1] && t[1] != t[2] && t[0] != t[2]);
            for (a, b) in [(t[0], t[1]), (t[1], t[2]), (t[2], t[0])] {
                *edges.entry((a, b)).or_default() += 1;
            }
        }
        for ((a, b), n) in &edges {
            assert_eq!((*n, edges.get(&(*b, *a))), (1, Some(&1)), "{a} {b}");
        }
        s.sides
            .iter()
            .map(|t| {
                let [a, b, c] = t.map(|i| s.corners[i as usize].map(|v| v as f64));
                (a[0] * (b[1] * c[2] - b[2] * c[1])
                    + a[1] * (b[2] * c[0] - b[0] * c[2])
                    + a[2] * (b[0] * c[1] - b[1] * c[0]))
                    / 6.0
            })
            .sum()
    }

    fn flat() -> Rule<impl Fn(Point) -> f32 + Sync> {
        Rule(|_| 0.0)
    }

    #[test]
    fn one_house_on_a_plate() {
        let b = Bounds::around((77.2, 28.6), 100.0);
        let c = b.middle();
        let (dx, dy) = (20.0 / 97_600.0, 20.0 / 111_195.0);
        let house = Building {
            ring: vec![c, (c.0 + dx, c.1), (c.0 + dx, c.1 + dy), (c.0, c.1 + dy)],
            base: 0.0,
            height: 20.0,
        };
        let s = city(
            b,
            &[house],
            &flat(),
            Wish {
                side: 100.0,
                ..Wish::default()
            },
        )
        .unwrap();
        // 200 m are 100 mm: a plate of 100 by 100 by 2 and a house of 10 by 10 by 10 with its feet.
        let v = check(&s);
        assert!((v / (20_000.0 + 1060.0) - 1.0).abs() < 0.01, "{v}");
        let highest = s.corners.iter().map(|c| c[2]).fold(0.0, f32::max);
        assert!((highest - 12.0).abs() < 0.05, "{highest}");
        let b = stl(&s);
        assert_eq!(b.len(), 84 + s.sides.len() * 50);
        let z = three_mf(&s, "Delhi & more").unwrap();
        let z = zip::Zip::open(&z).unwrap();
        let m = String::from_utf8(z.read("3D/3dmodel.model", 1 << 30).unwrap()).unwrap();
        assert_eq!(m.matches("<triangle ").count(), s.sides.len());
        assert!(m.contains("Delhi &amp; more"));
        assert_eq!(z.names().count(), 3);
    }

    #[test]
    fn a_real_piece_of_delhi_is_closed() {
        let f = crate::tiles::File::open(&file("cp.pmtiles")).unwrap();
        let at = (77.2195, 28.6315);
        let (x, y) = crate::mvt::piece(15, at);
        let mut l = vec![];
        for (i, j) in [(0, 0), (1, 0), (0, 1), (1, 1)] {
            if let Some(raw) = f.raw(15, x + i, y + j) {
                let plain = crate::area::format::unpack(raw, f.head.tiles, 1 << 26).unwrap();
                l.extend(crate::sky::shade::of_piece(&plain, 15, x + i, y + j).unwrap());
            }
        }
        let hill = Rule(|p: Point| ((p.0 - 77.2195) * 9000.0) as f32 + 200.0);
        let start = std::time::Instant::now();
        let s = city(Bounds::around(at, 500.0), &l, &hill, Wish::default()).unwrap();
        println!("{} sides in {} ms", s.sides.len(), start.elapsed().as_millis());
        assert!(s.sides.len() > 60_000);
        assert!(check(&s) > 0.0);
        assert!(s
            .corners
            .iter()
            .all(|c| c[0] >= -0.01 && c[0] <= 150.01 && c[1] >= -0.01 && c[2] >= 0.0));
    }

    #[test]
    fn strange_buildings_do_no_harm() {
        let mut d = Dice(2);
        let b = Bounds::around((10.0, 50.0), 150.0);
        for _ in 0..60 {
            let l: Vec<Building> = (0..20)
                .map(|_| Building {
                    // Lines that cross themselves, also over the edge.
                    ring: (0..3 + d.below(8))
                        .map(|_| {
                            (
                                d.between(b.west - 0.0005, b.east + 0.0005),
                                d.between(b.south - 0.0005, b.north + 0.0005),
                            )
                        })
                        .collect(),
                    base: if d.below(4) == 0 { 5.0 } else { 0.0 },
                    height: d.between(-2.0, 60.0),
                })
                .collect();
            check(&city(b, &l, &flat(), Wish::default()).unwrap());
        }
        let odd = [
            Building {
                ring: vec![],
                base: 0.0,
                height: 5.0,
            },
            Building {
                ring: vec![b.middle(); 4],
                base: 0.0,
                height: 5.0,
            },
            Building {
                ring: vec![(f64::NAN, 1.0), b.middle(), b.middle()],
                base: 0.0,
                height: 5.0,
            },
            Building {
                ring: vec![b.middle(), (10.1, 50.0), (10.0, 50.1)],
                base: 0.0,
                height: f64::INFINITY,
            },
        ];
        check(&city(b, &odd, &flat(), Wish::default()).unwrap());
        assert!(city(Bounds::around((10.0, 50.0), 1.0), &[], &flat(), Wish::default()).is_err());
        assert!(city(Bounds::around((10.0, 50.0), 90_000.0), &[], &flat(), Wish::default()).is_err());
    }
}
