//! What shines tonight: the brightest stars with a name, and the planets that eyes can see.
use crate::sky::{even_days, from_ecliptic, lifted, moon, seen, sun_true, Angles};
use crate::Point;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Sort {
    Star,
    Planet,
    Moon,
}

/// Something in the sky that eyes can see.
#[derive(Clone, Debug, PartialEq)]
pub struct Light {
    pub name: &'static str,
    /// The constellation of a star, in Latin. Empty for others.
    pub group: &'static str,
    pub sort: Sort,
    pub angles: Angles,
    /// Smaller is brighter. Eyes see up to 6 in the country and up to 3 in a city.
    pub magnitude: f64,
}

/// Name, constellation, magnitude, right ascension and declination of the year 2000. From the Hipparcos catalogue of ESA.
#[rustfmt::skip]
const STARS: &[(&str, &str, f64, f64, f64)] = &[
    ("Sirius", "Canis Major", -1.44, 101.287, -16.716),
    ("Canopus", "Carina", -0.62, 95.988, -52.696),
    ("Arcturus", "Bootes", -0.05, 213.915, 19.182),
    ("Rigil Kentaurus", "Centaurus", -0.01, 219.902, -60.834),
    ("Vega", "Lyra", 0.03, 279.235, 38.784),
    ("Capella", "Auriga", 0.08, 79.172, 45.998),
    ("Rigel", "Orion", 0.18, 78.634, -8.202),
    ("Procyon", "Canis Minor", 0.40, 114.825, 5.225),
    ("Achernar", "Eridanus", 0.45, 24.429, -57.237),
    ("Betelgeuse", "Orion", 0.45, 88.793, 7.407),
    ("Hadar", "Centaurus", 0.61, 210.956, -60.373),
    ("Altair", "Aquila", 0.76, 297.696, 8.868),
    ("Acrux", "Crux", 0.77, 186.650, -63.099),
    ("Aldebaran", "Taurus", 0.87, 68.980, 16.509),
    ("Spica", "Virgo", 0.98, 201.298, -11.161),
    ("Antares", "Scorpius", 1.06, 247.352, -26.432),
    ("Pollux", "Gemini", 1.16, 116.329, 28.026),
    ("Fomalhaut", "Piscis Austrinus", 1.17, 344.413, -29.622),
    ("Deneb", "Cygnus", 1.25, 310.358, 45.280),
    ("Mimosa", "Crux", 1.25, 191.930, -59.689),
    ("Regulus", "Leo", 1.36, 152.093, 11.967),
    ("Adhara", "Canis Major", 1.50, 104.656, -28.972),
    ("Castor", "Gemini", 1.58, 113.649, 31.888),
    ("Gacrux", "Crux", 1.59, 187.791, -57.113),
    ("Shaula", "Scorpius", 1.62, 263.402, -37.104),
    ("Bellatrix", "Orion", 1.64, 81.283, 6.350),
    ("Elnath", "Taurus", 1.65, 81.573, 28.607),
    ("Miaplacidus", "Carina", 1.67, 138.300, -69.717),
    ("Alnilam", "Orion", 1.69, 84.053, -1.202),
    ("Alnair", "Grus", 1.73, 332.058, -46.961),
    ("Alnitak", "Orion", 1.74, 85.190, -1.943),
    ("Alioth", "Ursa Major", 1.76, 193.507, 55.960),
    ("Kaus Australis", "Sagittarius", 1.79, 276.043, -34.385),
    ("Mirfak", "Perseus", 1.79, 51.081, 49.861),
    ("Dubhe", "Ursa Major", 1.81, 165.932, 61.751),
    ("Wezen", "Canis Major", 1.83, 107.098, -26.393),
    ("Alkaid", "Ursa Major", 1.85, 206.885, 49.313),
    ("Avior", "Carina", 1.86, 125.628, -59.509),
    ("Menkalinan", "Auriga", 1.90, 89.882, 44.947),
    ("Atria", "Triangulum Australe", 1.91, 252.166, -69.028),
    ("Alhena", "Gemini", 1.93, 99.428, 16.399),
    ("Peacock", "Pavo", 1.94, 306.412, -56.735),
    ("Polaris", "Ursa Minor", 1.97, 37.955, 89.264),
    ("Mirzam", "Canis Major", 1.98, 95.675, -17.956),
    ("Alphard", "Hydra", 1.99, 141.897, -8.659),
    ("Algieba", "Leo", 2.01, 154.993, 19.841),
    ("Hamal", "Aries", 2.01, 31.793, 23.462),
    ("Diphda", "Cetus", 2.04, 10.897, -17.987),
    ("Nunki", "Sagittarius", 2.05, 283.816, -26.297),
    ("Menkent", "Centaurus", 2.06, 211.671, -36.370),
    ("Alpheratz", "Andromeda", 2.07, 2.097, 29.090),
    ("Kochab", "Ursa Minor", 2.07, 222.676, 74.156),
    ("Mirach", "Andromeda", 2.07, 17.433, 35.621),
    ("Saiph", "Orion", 2.07, 86.939, -9.670),
    ("Rasalhague", "Ophiuchus", 2.08, 263.734, 12.560),
    ("Algol", "Perseus", 2.09, 47.042, 40.956),
    ("Almach", "Andromeda", 2.10, 30.975, 42.330),
    ("Denebola", "Leo", 2.14, 177.265, 14.572),
    ("Naos", "Puppis", 2.21, 120.896, -40.003),
    ("Alphecca", "Corona Borealis", 2.22, 233.672, 26.715),
    ("Mizar", "Ursa Major", 2.23, 200.981, 54.925),
    ("Sadr", "Cygnus", 2.23, 305.557, 40.257),
    ("Suhail", "Vela", 2.23, 136.999, -43.433),
    ("Eltanin", "Draco", 2.24, 269.152, 51.489),
    ("Schedar", "Cassiopeia", 2.24, 10.127, 56.537),
    ("Mintaka", "Orion", 2.25, 83.002, -0.299),
    ("Caph", "Cassiopeia", 2.28, 2.295, 59.150),
    ("Merak", "Ursa Major", 2.34, 165.460, 56.382),
    ("Izar", "Bootes", 2.35, 221.247, 27.074),
    ("Enif", "Pegasus", 2.38, 326.046, 9.875),
    ("Ankaa", "Phoenix", 2.40, 6.571, -42.306),
    ("Phecda", "Ursa Major", 2.41, 178.458, 53.695),
    ("Sabik", "Ophiuchus", 2.43, 257.595, -15.725),
    ("Scheat", "Pegasus", 2.44, 345.944, 28.083),
    ("Alderamin", "Cepheus", 2.45, 319.645, 62.586),
    ("Markab", "Pegasus", 2.49, 346.190, 15.205),
    ("Menkar", "Cetus", 2.54, 45.570, 4.090),
    ("Arneb", "Lepus", 2.58, 83.183, -17.822),
    ("Gienah", "Corvus", 2.58, 183.952, -17.542),
    ("Unukalhai", "Serpens Caput", 2.63, 236.067, 6.426),
    ("Tarazed", "Aquila", 2.72, 296.565, 10.613),
    ("Zubenelgenubi", "Libra", 2.75, 222.720, -16.042),
    ("Cebalrai", "Ophiuchus", 2.76, 265.868, 4.567),
    ("Rasalgethi", "Hercules", 2.78, 258.662, 14.390),
    ("Nihal", "Lepus", 2.81, 82.061, -20.759),
    ("Algenib", "Pegasus", 2.83, 3.309, 15.184),
    ("Alcyone", "Taurus", 2.85, 56.871, 24.105),
    ("Vindemiatrix", "Virgo", 2.85, 195.544, 10.959),
    ("Acamar", "Eridanus", 2.88, 44.565, -40.305),
    ("Sadalmelik", "Aquarius", 2.95, 331.446, -0.320),
    ("Zaurak", "Eridanus", 2.97, 59.507, -13.509),
    ("Minkar", "Corvus", 3.02, 182.531, -22.620),
    ("Albireo", "Cygnus", 3.05, 292.680, 27.960),
    ("Alfirk", "Cepheus", 3.23, 322.165, 70.561),
    ("Sulafat", "Lyra", 3.25, 284.736, 32.690),
    ("Megrez", "Ursa Major", 3.32, 183.857, 57.033),
    ("Sheliak", "Lyra", 3.52, 282.520, 33.363),
    ("Thuban", "Draco", 3.67, 211.097, 64.376),
    ("Alshain", "Aquila", 3.71, 298.828, 6.407),
];

/// Way of a planet around the sun at the year 2000 and its change in a century: size, how far from round, tilt, longitude,
/// longitude of the nearest point, and of the rising node. From JPL, "Keplerian elements for approximate positions".
struct Way {
    name: &'static str,
    at: [f64; 6],
    by: [f64; 6],
    /// Magnitude at one unit from sun and earth, and its change with each degree of phase.
    light: (f64, f64),
}

#[rustfmt::skip]
const EARTH: Way = Way {
    name: "", light: (0.0, 0.0),
    at: [1.000_002_61, 0.016_711_23, -0.000_015_31, 100.464_571_66, 102.937_681_93, 0.0],
    by: [0.000_005_62, -0.000_043_92, -0.012_946_68, 35_999.372_449_81, 0.323_273_64, 0.0],
};

#[rustfmt::skip]
const PLANETS: [Way; 5] = [
    Way { name: "Mercury", light: (-0.42, 0.03),
        at: [0.387_099_27, 0.205_635_93, 7.004_979_02, 252.250_323_5, 77.457_796_28, 48.330_765_93],
        by: [0.000_000_37, 0.000_019_06, -0.005_947_49, 149_472.674_111_75, 0.160_476_89, -0.125_340_81] },
    Way { name: "Venus", light: (-4.4, 0.013),
        at: [0.723_335_66, 0.006_776_72, 3.394_676_05, 181.979_099_5, 131.602_467_18, 76.679_842_55],
        by: [0.000_003_9, -0.000_041_07, -0.000_788_9, 58_517.815_387_29, 0.002_683_29, -0.277_694_18] },
    Way { name: "Mars", light: (-1.52, 0.016),
        at: [1.523_710_34, 0.093_394_1, 1.849_691_42, -4.553_432_05, -23.943_629_59, 49.559_538_91],
        by: [0.000_018_47, 0.000_078_82, -0.008_131_31, 19_140.302_684_99, 0.444_410_88, -0.292_573_43] },
    Way { name: "Jupiter", light: (-9.4, 0.005),
        at: [5.202_887, 0.048_386_24, 1.304_396_95, 34.396_440_51, 14.728_479_83, 100.473_909_09],
        by: [-0.000_116_07, -0.000_132_53, -0.001_837_14, 3_034.746_127_75, 0.212_526_68, 0.204_691_06] },
    Way { name: "Saturn", light: (-9.2, 0.04),
        at: [9.536_675_94, 0.053_861_79, 2.485_991_87, 49.954_244_23, 92.598_878_31, 113.662_424_48],
        by: [-0.001_250_6, -0.000_509_91, 0.001_936_09, 1_222.493_622_01, -0.418_972_16, -0.288_677_94] },
];

/// The sky turns a little each century against the first point of spring.
const TURN: f64 = 1.396_971;

fn around_sun(w: &Way, t: f64) -> [f64; 3] {
    let v: Vec<f64> = w.at.iter().zip(w.by).map(|(a, b)| a + b * t).collect();
    let (a, e) = (v[0], v[1]);
    let m = (v[3] - v[4]).rem_euclid(360.0).to_radians();
    let mut x = m;
    for _ in 0..8 {
        x -= (x - e * x.sin() - m) / (1.0 - e * x.cos());
    }
    let (p, q) = (a * (x.cos() - e), a * (1.0 - e * e).sqrt() * x.sin());
    let (o, n, i) = ((v[4] - v[5]).to_radians(), v[5].to_radians(), v[2].to_radians());
    let (so, co, sn, cn, si, ci) = (o.sin(), o.cos(), n.sin(), n.cos(), i.sin(), i.cos());
    [
        (co * cn - so * sn * ci) * p + (-so * cn - co * sn * ci) * q,
        (co * sn + so * cn * ci) * p + (-so * sn + co * cn * ci) * q,
        so * si * p + co * si * q,
    ]
}

fn planet(w: &Way, at: Point, when: f64) -> Light {
    let t = even_days(when) / 36_525.0;
    let e = around_sun(&EARTH, t);
    let long = |v: [f64; 3]| (v[0] * v[0] + v[1] * v[1] + v[2] * v[2]).sqrt();
    let (mut p, mut d) = (around_sun(w, t), [0.0; 3]);
    for _ in 0..2 {
        d = [p[0] - e[0], p[1] - e[1], p[2] - e[2]];
        // Its light left some minutes ago.
        p = around_sun(w, t - long(d) * 0.005_775_5 / 36_525.0);
    }
    let (far, r, s) = (long(d), long(p), long(e));
    let lon = d[1].atan2(d[0]).to_degrees() + TURN * t;
    let lat = (d[2] / far).asin().to_degrees();
    let phase = ((r * r + far * far - s * s) / (2.0 * r * far))
        .clamp(-1.0, 1.0)
        .acos()
        .to_degrees();
    Light {
        name: w.name,
        group: "",
        sort: Sort::Planet,
        angles: seen(from_ecliptic(lon, lat, t), at, when),
        magnitude: w.light.0 + 5.0 * (r * far).log10() + w.light.1 * phase,
    }
}

fn star(s: &(&'static str, &'static str, f64, f64, f64), at: Point, when: f64) -> Light {
    let t = even_days(when) / 36_525.0;
    let (ra, de) = (s.3.to_radians(), s.4.to_radians());
    // The change of its place in the lists since the year 2000.
    let (m, n) = (1.281_2 * t, 0.556_7 * t);
    let to = if s.4.abs() < 85.0 {
        (s.3 + m + n * ra.sin() * de.tan(), s.4 + n * ra.cos())
    } else {
        (s.3, s.4)
    };
    Light {
        name: s.0,
        group: s.1,
        sort: Sort::Star,
        angles: seen(to, at, when),
        magnitude: s.2,
    }
}

/// Everything above the horizon that eyes can see at that moment, the brightest first. By day only what stands out
/// against the sky: the moon, and Venus.
pub fn tonight(at: Point, when: i64) -> Vec<Light> {
    let w = when as f64;
    let sun = sun_true(at, w).height;
    // The sky gets dark step by step.
    let faintest = match sun {
        s if s > -1.0 => -3.5,
        s if s > -6.0 => 0.0,
        s if s > -12.0 => 3.0,
        _ => 6.0,
    };
    let m = moon(at, when);
    let mut l: Vec<Light> = PLANETS.iter().map(|p| planet(p, at, w)).collect();
    l.extend(STARS.iter().map(|s| star(s, at, w)));
    l.push(Light {
        name: "Moon",
        group: "",
        sort: Sort::Moon,
        angles: m.angles,
        // Full it is a million times brighter than the first stars.
        magnitude: -12.7 + 9.0 * (1.0 - m.lit),
    });
    for x in l.iter_mut().filter(|x| x.sort != Sort::Moon) {
        x.angles.height += lifted(x.angles.height);
    }
    l.retain(|x| x.angles.height > 0.0 && x.magnitude < faintest && !(x.sort == Sort::Moon && m.lit < 0.01));
    l.sort_by(|a, b| a.magnitude.total_cmp(&b.magnitude));
    l
}

/// One star or planet by name, also below the horizon.
pub fn light(name: &str, at: Point, when: i64) -> Option<Light> {
    let w = when as f64;
    PLANETS
        .iter()
        .find(|p| p.name == name)
        .map(|p| planet(p, at, w))
        .or_else(|| STARS.iter().find(|s| s.0 == name).map(|s| star(s, at, w)))
}
