//! What is usual in a country where no sign is mapped, and where nobody may be warned of cameras.
use crate::route::Kind;

/// km/h: in towns, outside, on roads with separated lanes, on motorways. Two letters for the country.
/// The numbers are the general limits for cars. A state inside a country can have others. Compared on 25 December 2026 with
/// "Default speed limits" of the wiki of OpenStreetMap, which names the law of each country.
const LIMITS: &[(&str, [u8; 4])] = &[
    ("AE", [40, 100, 100, 120]),
    ("AR", [40, 110, 120, 130]),
    ("AT", [50, 100, 100, 130]),
    ("AU", [50, 100, 100, 110]),
    ("BD", [50, 80, 80, 80]),
    ("BE", [50, 70, 120, 120]),
    ("BR", [50, 100, 110, 110]),
    ("CA", [50, 80, 90, 100]),
    ("CH", [50, 80, 100, 120]),
    ("CN", [50, 70, 100, 120]),
    ("CZ", [50, 90, 110, 130]),
    ("DE", [50, 100, 130, 0]),
    ("DK", [50, 80, 80, 130]),
    ("ES", [30, 90, 90, 120]),
    ("FI", [50, 80, 100, 120]),
    ("FR", [50, 80, 110, 130]),
    ("GB", [48, 96, 112, 112]),
    ("GR", [30, 90, 110, 130]),
    ("HU", [50, 90, 110, 130]),
    ("ID", [50, 80, 80, 100]),
    ("IE", [50, 80, 100, 120]),
    ("IN", [50, 70, 100, 120]),
    ("IT", [50, 90, 110, 130]),
    ("JP", [40, 60, 60, 100]),
    ("KR", [50, 60, 80, 100]),
    ("LK", [50, 70, 70, 100]),
    ("MX", [50, 80, 100, 110]),
    ("MY", [50, 90, 90, 110]),
    ("NL", [50, 80, 100, 100]),
    ("NO", [50, 80, 90, 110]),
    ("NP", [40, 70, 70, 80]),
    ("NZ", [50, 100, 100, 100]),
    ("PH", [30, 80, 80, 100]),
    ("PK", [50, 70, 90, 120]),
    ("PL", [50, 90, 100, 140]),
    ("PT", [50, 90, 100, 120]),
    ("RO", [50, 90, 100, 130]),
    ("RU", [60, 90, 90, 110]),
    ("SA", [50, 90, 110, 120]),
    ("SE", [50, 70, 90, 110]),
    ("SG", [50, 50, 50, 90]),
    ("TH", [80, 90, 90, 120]),
    ("TR", [50, 90, 110, 120]),
    ("UA", [50, 90, 110, 130]),
    ("US", [40, 88, 104, 104]),
    ("VN", [50, 80, 90, 120]),
    ("ZA", [60, 100, 120, 120]),
];

/// The usual limit in km/h where there is no sign. Nothing when the country is not known, or has none on such a road.
pub fn usual_limit(country: &str, kind: Kind, town: bool) -> Option<u8> {
    let l = LIMITS.iter().find(|l| l.0.eq_ignore_ascii_case(country))?.1;
    let v = match kind {
        Kind::Motorway => l[3],
        Kind::Trunk if !town => l[2],
        Kind::Primary | Kind::Secondary | Kind::Tertiary | Kind::Road if !town => l[1],
        Kind::Trunk | Kind::Primary | Kind::Secondary | Kind::Tertiary | Kind::Road | Kind::Residential => l[0],
        // Living streets, drives and tracks differ from town to town.
        _ => return None,
    };
    (v > 0).then_some(v)
}

/// Whether a driver may be told of speed cameras while driving. Where the law forbids it, nothing is shown or said.
pub fn cameras_allowed(country: &str) -> bool {
    !["CH", "CY", "DE", "FR", "MK"]
        .iter()
        .any(|c| c.eq_ignore_ascii_case(country))
}

/// Where distances are in miles.
pub fn miles(country: &str) -> bool {
    ["GB", "LR", "MM", "US"].iter().any(|c| c.eq_ignore_ascii_case(country))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn limits_and_laws() {
        assert_eq!(usual_limit("in", Kind::Residential, true), Some(50));
        assert_eq!(usual_limit("DE", Kind::Motorway, false), None);
        assert_eq!(usual_limit("FR", Kind::Secondary, false), Some(80));
        assert_eq!(usual_limit("XX", Kind::Primary, true), None);
        assert!(!cameras_allowed("de") && cameras_allowed("IN") && miles("US") && !miles("IN"));
        assert!(LIMITS.windows(2).all(|w| w[0].0 < w[1].0));
    }
}
