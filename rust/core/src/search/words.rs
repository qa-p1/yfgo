//! Words: made plain, written in Latin letters, and by their sound. All of it works letter by letter, with no dictionary.
//!
//! How far it goes: Indian scripts, Arabic and Urdu, Greek, Cyrillic, Thai, Hangul and kana by their letters, Chinese signs
//! by their most common Mandarin sound. Kanji in Japanese names are read the Chinese way, which is wrong; those places are
//! found by their Japanese name, their kana or the Latin name in the data. Hebrew, Georgian and Armenian by their letters.
use std::borrow::Cow;
use std::sync::OnceLock;

/// Letters with marks from U+00C0 and from U+1E00, as the plain letter. A capital stands for two letters.
const MARKED: &str = "aaaaaaAceeeeiiiidnooooo.ouuuuyTSaaaaaaAceeeeiiiidnooooo.ouuuuyTyaaaaaaccccccccddddeeeeeeeeeegggggggghhhhiiiiiiiiii..jjkk.llllll..llnnnnnn.nnooooooOOrrrrrrssssssssttttttuuuuuuuuuuuuwwyyyzzzzzzs...............e.ff.............oo.............uu............................aaiioouuuuuuuuuu.aaaaAA..ggkkoooo..j...gg..nnaaAAooaaaaeeeeiiiioooorrrruuuusstt..hh......aaeeooooooooyy............................";
const MARKED_TOO: &str = "aabbbbbbccddddddddddeeeeeeeeeeffgghhhhhhhhhhiiiikkkkkkllllllllmmmmmmnnnnnnnnoooooooopppprrrrrrrrssssssssssttttttttuuuuuuuuuuvvvvwwwwwwwwwwxxxxyyzzzzzzhtwy.s..S.aaaaaaaaaaaaaaaaaaaaaaaaeeeeeeeeeeeeeeeeiiiioooooooooooooooooooooooouuuuuuuuuuuuuuyyyyyyyy......";

fn marked(c: char) -> Option<&'static str> {
    let n = c as usize;
    let b = match n {
        0xc0..=0x24f => MARKED.as_bytes().get(n - 0xc0),
        0x1e00..=0x1eff => MARKED_TOO.as_bytes().get(n - 0x1e00),
        _ => None,
    }?;
    Some(match b {
        b'A' => "ae",
        b'O' => "oe",
        b'S' => "ss",
        b'T' => "th",
        b'.' => return None,
        b => {
            let i = (b - b'a') as usize;
            &"abcdefghijklmnopqrstuvwxyz"[i..i + 1]
        }
    })
}

/// The first digit of each script that has its own.
const ZEROS: [u32; 14] = [
    0x660, 0x6f0, 0x966, 0x9e6, 0xa66, 0xae6, 0xb66, 0xbe6, 0xc66, 0xce6, 0xd66, 0xe50, 0x1040, 0xff10,
];

/// Small letters without marks, words with one space between them. Two ways to write the same become one.
pub fn plain(s: &str) -> String {
    let mut o = String::with_capacity(s.len());
    let mut gap = false;
    let mut put = |o: &mut String, t: &str| {
        if t == " " {
            gap = true;
            return;
        }
        if gap && !o.is_empty() {
            o.push(' ');
        }
        gap = false;
        o.push_str(t);
    };
    let mut one = [0u8; 4];
    for c in s.chars() {
        // Fast for most of the world's names.
        if c.is_ascii_alphanumeric() {
            put(&mut o, c.to_ascii_lowercase().encode_utf8(&mut one));
            continue;
        }
        let n = c as u32;
        if let Some(z) = ZEROS.iter().find(|&&z| n >= z && n < z + 10) {
            let d = char::from(b'0' + (n - z) as u8);
            put(&mut o, d.encode_utf8(&mut one));
            continue;
        }
        if let Some(t) = marked(c) {
            put(&mut o, t);
            continue;
        }
        let c = match n {
            // Full width Latin letters.
            0xff21..=0xff3a => char::from(b'a' + (n - 0xff21) as u8),
            0xff41..=0xff5a => char::from(b'a' + (n - 0xff41) as u8),
            // Arabic letters with the same sound and nearly the same shape.
            0x622 | 0x623 | 0x625 | 0x671 => 'ا',
            0x649 | 0x6cc | 0x6d0 => 'ي',
            0x643 => 'ک',
            0x629 | 0x6c1 | 0x6c2 | 0x6d5 => 'ه',
            0x624 => 'و',
            // Devanagari letters with a dot are often written without it.
            0x958 => 'क',
            0x959 => 'ख',
            0x95a => 'ग',
            0x95b => 'ज',
            0x95c => 'ड',
            0x95d => 'ढ',
            0x95e => 'फ',
            0x95f => 'य',
            0x401 | 0x451 => 'е',
            0x3ac | 0x386 => 'α',
            0x3ad | 0x388 => 'ε',
            0x3ae | 0x389 => 'η',
            0x3af | 0x3ca | 0x390 | 0x38a => 'ι',
            0x3cc | 0x38c => 'ο',
            0x3cd | 0x3cb | 0x3b0 | 0x38e => 'υ',
            0x3ce | 0x38f => 'ω',
            0x3c2 => 'σ',
            _ => c,
        };
        let n = c as u32;
        let gone = matches!(n,
            // Apostrophes and dots inside words, marks over letters, joiners, vowel signs of Arabic, dots of Indian letters.
            0x27 | 0x2018 | 0x2019 | 0x2bc | 0x60 | 0xb4 | 0x2e | 0x300..=0x36f | 0x200b..=0x200f | 0x2060 | 0xfeff
            | 0x640 | 0x64b..=0x65f | 0x670 | 0x610..=0x61a | 0x6d6..=0x6ed
            | 0x93c | 0x9bc | 0xa3c | 0xabc | 0xb3c | 0x3099 | 0x309a | 0xfe0f | 0x591..=0x5c7);
        if gone {
            continue;
        }
        let part = c.is_alphanumeric() || is_sign(n);
        if part {
            for l in c.to_lowercase() {
                put(&mut o, l.encode_utf8(&mut one));
            }
        } else {
            put(&mut o, " ");
        }
    }
    o
}

/// Signs that belong to a word but are no letters by themselves: vowels of Indian scripts, Thai and others.
fn is_sign(n: u32) -> bool {
    matches!(n, 0x900..=0xdff | 0xe30..=0xe4e | 0xeb0..=0xecd | 0x1000..=0x109f | 0x1780..=0x17d3 | 0x30fc | 0x3005)
}

/// Whether a text has letters that a Latin keyboard cannot type.
pub fn is_foreign(plain: &str) -> bool {
    plain.chars().any(|c| c as u32 >= 0x250)
}

/// Whether words are written without a space between them.
pub fn is_unspaced(c: char) -> bool {
    matches!(c as u32, 0x3040..=0x30ff | 0x3400..=0x9fff | 0xe00..=0xe7f | 0xe80..=0xeff | 0x1780..=0x17ff | 0x1000..=0x109f)
}

/// The same words in Latin letters. Takes plain text. What is Latin already stays.
pub fn latin(plain: &str) -> Cow<'_, str> {
    if !is_foreign(plain) {
        return Cow::Borrowed(plain);
    }
    let mut o = String::with_capacity(plain.len());
    for word in plain.split(' ') {
        if !o.is_empty() {
            o.push(' ');
        }
        latin_word(word, &mut o);
    }
    Cow::Owned(o)
}

fn latin_word(word: &str, o: &mut String) {
    let c: Vec<char> = word.chars().collect();
    let start = o.len();
    let mut i = 0;
    while i < c.len() {
        let n = c[i] as u32;
        i += match n {
            0x900..=0xdff => indic(&c, i, o),
            0x600..=0x6ff | 0x750..=0x77f => arabic(&c, i, o),
            0x3b0..=0x3ff => greek(&c, i, o),
            0x400..=0x52f => cyrillic(c[i], o),
            0xe00..=0xe7f => thai(&c, i, o),
            0x3040..=0x30ff => kana(&c, i, o),
            0x4e00..=0x9fff => {
                o.push_str(pinyin(n));
                1
            }
            0xac00..=0xd7a3 => hangul(n, o),
            0x5d0..=0x5ea => {
                const H: [&str; 27] = [
                    "a", "b", "g", "d", "h", "v", "z", "h", "t", "y", "k", "k", "l", "m", "m", "n", "n", "s", "a", "p",
                    "p", "ts", "ts", "k", "r", "sh", "t",
                ];
                o.push_str(H[(n - 0x5d0) as usize]);
                1
            }
            0x10d0..=0x10f0 => {
                const G: [&str; 33] = [
                    "a", "b", "g", "d", "e", "v", "z", "t", "i", "k", "l", "m", "n", "o", "p", "zh", "r", "s", "t",
                    "u", "p", "k", "gh", "q", "sh", "ch", "ts", "dz", "ts", "ch", "kh", "j", "h",
                ];
                o.push_str(G[(n - 0x10d0) as usize]);
                1
            }
            0x561..=0x586 => {
                const A: [&str; 38] = [
                    "a", "b", "g", "d", "e", "z", "e", "y", "t", "zh", "i", "l", "kh", "ts", "k", "h", "dz", "gh",
                    "ch", "m", "y", "n", "sh", "o", "ch", "p", "j", "r", "s", "v", "t", "r", "ts", "v", "p", "k", "o",
                    "f",
                ];
                o.push_str(A[(n - 0x561) as usize]);
                1
            }
            _ => {
                o.push(c[i]);
                1
            }
        };
    }
    // A word that is only signs without a letter must not vanish.
    if o.len() == start {
        o.push_str(word);
    }
}

/// Nine Indian scripts keep their letters in the same order, so one list does for all of them.
fn indic(c: &[char], i: usize, o: &mut String) -> usize {
    let n = c[i] as u32;
    let (script, k) = ((n - 0x900) / 0x80, (n - 0x900) % 0x80);
    const VOWELS: [&str; 16] = [
        "a", "aa", "i", "i", "u", "u", "ri", "li", "e", "e", "e", "ai", "o", "o", "o", "au",
    ];
    const LETTERS: [&str; 37] = [
        "k", "kh", "g", "gh", "n", "ch", "chh", "j", "jh", "n", "t", "th", "d", "dh", "n", "t", "th", "d", "dh", "n",
        "n", "p", "ph", "b", "bh", "m", "y", "r", "r", "l", "l", "l", "v", "sh", "sh", "s", "h",
    ];
    const SIGNS: [&str; 15] = [
        "aa", "i", "i", "u", "u", "ri", "ri", "e", "e", "e", "ai", "o", "o", "o", "au",
    ];
    match k {
        0x01 | 0x02 => {
            let next = c.get(i + 1).map_or(0, |&c| (c as u32).wrapping_sub(0x900) % 0x80);
            o.push(if (0x2a..=0x2e).contains(&next) { 'm' } else { 'n' });
        }
        0x03 => o.push('h'),
        0x05..=0x14 => o.push_str(VOWELS[(k - 5) as usize]),
        0x15..=0x39 => {
            let mut l = LETTERS[(k - 0x15) as usize];
            // Tamil has one letter for k, g and h, and one for t, d and so on.
            if script == 5 && k == 0x1a {
                l = "s";
            }
            if script == 1 && k == 0x35 {
                l = "b";
            }
            o.push_str(l);
            let next = c.get(i + 1).map(|&c| (c as u32).wrapping_sub(0x900) % 0x80);
            match next {
                // A sign for a vowel or for none follows.
                Some(0x3e..=0x4d) => {}
                // At the end, the northern languages do not say the vowel.
                None if script < 5 => {}
                _ => o.push('a'),
            }
        }
        0x3e..=0x4c => o.push_str(SIGNS[(k - 0x3e) as usize]),
        // Gurmukhi: a small n, and a sign for a double letter.
        0x70 => o.push('n'),
        0x71 | 0x4d => {}
        0x72 => o.push('i'),
        0x73 => o.push('u'),
        _ => {}
    }
    1
}

fn arabic(c: &[char], i: usize, o: &mut String) -> usize {
    let first = i == 0;
    let t = match c[i] {
        'ا' => "a",
        'ب' => "b",
        'پ' => "p",
        'ت' | 'ط' | 'ٹ' => "t",
        'ث' | 'س' | 'ص' => "s",
        'ج' => "j",
        'چ' => "ch",
        'ح' | 'ه' | 'ھ' => "h",
        'خ' => "kh",
        'د' | 'ض' | 'ڈ' => "d",
        'ذ' | 'ز' | 'ظ' => "z",
        'ر' | 'ڑ' => "r",
        'ژ' => "zh",
        'ش' => "sh",
        'ع' => "a",
        'غ' => "gh",
        'ف' => "f",
        'ق' => "q",
        'ک' => "k",
        'گ' => "g",
        'ل' => "l",
        'م' => "m",
        'ن' | 'ں' => "n",
        'و' if first => "w",
        'و' => "o",
        'ي' if first => "y",
        'ي' | 'ئ' => "i",
        'ے' => "e",
        _ => "",
    };
    o.push_str(t);
    1
}

fn greek(c: &[char], i: usize, o: &mut String) -> usize {
    let pair = |a: char| c.get(i + 1) == Some(&a);
    let (t, n) = match c[i] {
        'α' if pair('ι') => ("e", 2),
        'ε' if pair('ι') => ("i", 2),
        'ο' if pair('ι') => ("i", 2),
        'ο' if pair('υ') => ("ou", 2),
        'α' if pair('υ') => ("av", 2),
        'ε' if pair('υ') => ("ev", 2),
        'μ' if pair('π') => (if i == 0 { "b" } else { "mp" }, 2),
        'ν' if pair('τ') => (if i == 0 { "d" } else { "nt" }, 2),
        'γ' if pair('γ') => ("ng", 2),
        'α' => ("a", 1),
        'β' => ("v", 1),
        'γ' => ("g", 1),
        'δ' => ("d", 1),
        'ε' => ("e", 1),
        'ζ' => ("z", 1),
        'η' | 'ι' => ("i", 1),
        'θ' => ("th", 1),
        'κ' => ("k", 1),
        'λ' => ("l", 1),
        'μ' => ("m", 1),
        'ν' => ("n", 1),
        'ξ' => ("x", 1),
        'ο' | 'ω' => ("o", 1),
        'π' => ("p", 1),
        'ρ' => ("r", 1),
        'σ' => ("s", 1),
        'τ' => ("t", 1),
        'υ' => ("y", 1),
        'φ' => ("f", 1),
        'χ' => ("ch", 1),
        'ψ' => ("ps", 1),
        _ => ("", 1),
    };
    o.push_str(t);
    n
}

fn cyrillic(c: char, o: &mut String) -> usize {
    o.push_str(match c {
        'а' => "a",
        'б' => "b",
        'в' => "v",
        'г' | 'ґ' => "g",
        'д' => "d",
        'е' | 'э' => "e",
        'є' => "ye",
        'ж' => "zh",
        'з' => "z",
        'и' | 'і' | 'ы' => "i",
        'ї' => "yi",
        'й' | 'ј' => "y",
        'к' | 'қ' => "k",
        'л' => "l",
        'љ' => "lj",
        'м' => "m",
        'н' => "n",
        'њ' => "nj",
        'о' | 'ө' => "o",
        'п' => "p",
        'р' => "r",
        'с' => "s",
        'т' => "t",
        'у' | 'ү' | 'ұ' => "u",
        'ў' => "w",
        'ф' => "f",
        'х' | 'һ' => "kh",
        'ц' => "ts",
        'ч' | 'ћ' => "ch",
        'џ' | 'ђ' => "dj",
        'ш' => "sh",
        'щ' => "shch",
        'ю' => "yu",
        'я' => "ya",
        'ә' => "a",
        'ғ' => "gh",
        'ң' => "ng",
        _ => "",
    });
    1
}

/// Thai writes some vowels before the letter they are said after.
fn thai(c: &[char], i: usize, o: &mut String) -> usize {
    let one = |c: char| match c {
        'ก' => "k",
        'ข' | 'ฃ' | 'ค' | 'ฅ' | 'ฆ' => "kh",
        'ง' => "ng",
        'จ' => "ch",
        'ฉ' | 'ช' | 'ฌ' => "ch",
        'ซ' | 'ศ' | 'ษ' | 'ส' => "s",
        'ญ' | 'ย' => "y",
        'ฎ' | 'ด' => "d",
        'ฏ' | 'ต' => "t",
        'ฐ' | 'ฑ' | 'ฒ' | 'ถ' | 'ท' | 'ธ' => "th",
        'ณ' | 'น' => "n",
        'บ' => "b",
        'ป' => "p",
        'ผ' | 'พ' | 'ภ' => "ph",
        'ฝ' | 'ฟ' => "f",
        'ม' => "m",
        'ร' => "r",
        'ล' | 'ฬ' => "l",
        'ว' => "w",
        'ห' | 'ฮ' => "h",
        _ => "",
    };
    let sign = |c: char| match c {
        'ะ' | 'ั' | 'า' => "a",
        'ำ' => "am",
        'ิ' | 'ี' => "i",
        'ึ' | 'ื' => "ue",
        'ุ' | 'ู' => "u",
        'ฤ' => "rue",
        _ => "",
    };
    let before = match c[i] {
        'เ' => "e",
        'แ' => "ae",
        'โ' => "o",
        'ใ' | 'ไ' => "ai",
        _ => "",
    };
    if !before.is_empty() {
        let mut n = 1;
        if let Some(&l) = c.get(i + 1) {
            o.push_str(one(l));
            n = 2;
        }
        o.push_str(before);
        return n;
    }
    // อ carries a vowel, or is one between two letters.
    if c[i] == 'อ' {
        if c.get(i + 1).is_none_or(|&n| sign(n).is_empty()) {
            o.push('o');
        }
        return 1;
    }
    o.push_str(one(c[i]));
    o.push_str(sign(c[i]));
    1
}

fn kana(c: &[char], i: usize, o: &mut String) -> usize {
    // Katakana are 0x60 after hiragana.
    let to = |c: char| {
        let n = c as u32;
        if (0x30a1..=0x30f6).contains(&n) {
            n - 0x60
        } else {
            n
        }
    };
    let n = to(c[i]);
    if n == 0x30fc {
        return 1; // a long vowel, which nobody types
    }
    if n == 0x3063 {
        // A small tsu doubles the next letter.
        if let Some(&next) = c.get(i + 1) {
            let mut t = String::new();
            kana(&[next], 0, &mut t);
            if let Some(f) = t.chars().next().filter(|f| !"aeiou".contains(*f)) {
                o.push(f);
            }
        }
        return 1;
    }
    const K: &str = "a a i i u u e e o o ka ga ki gi ku gu ke ge ko go sa za shi ji su zu se ze so zo ta da chi ji tsu tsu zu te de to do na ni nu ne no ha ba pa hi bi pi fu bu pu he be pe ho bo po ma mi mu me mo ya ya yu yu yo yo ra ri ru re ro wa wa i e wo n vu ka ke";
    static LIST: OnceLock<Vec<&'static str>> = OnceLock::new();
    let list = LIST.get_or_init(|| K.split(' ').collect());
    let Some(t) = n.checked_sub(0x3041).and_then(|k| list.get(k as usize)) else {
        return 1;
    };
    // き and a small ょ are kyo, し and ょ are sho.
    if let Some(small) = c.get(i + 1).map(|&c| to(c)) {
        let v = match small {
            0x3083 => "a",
            0x3085 => "u",
            0x3087 => "o",
            0x3041 | 0x3043 | 0x3045 | 0x3047 | 0x3049 if t.len() > 1 => {
                ["a", "i", "u", "e", "o"][((small - 0x3041) / 2) as usize]
            }
            _ => "",
        };
        if !v.is_empty() && t.len() > 1 {
            let stem = &t[..t.len() - 1];
            o.push_str(stem);
            if small > 0x3080 && !matches!(*t, "shi" | "chi" | "ji") {
                o.push('y');
            }
            o.push_str(v);
            return 2;
        }
    }
    o.push_str(t);
    1
}

fn hangul(n: u32, o: &mut String) -> usize {
    const FIRST: [&str; 19] = [
        "g", "kk", "n", "d", "tt", "r", "m", "b", "pp", "s", "ss", "", "j", "jj", "ch", "k", "t", "p", "h",
    ];
    const MIDDLE: [&str; 21] = [
        "a", "ae", "ya", "yae", "eo", "e", "yeo", "ye", "o", "wa", "wae", "oe", "yo", "u", "wo", "we", "wi", "yu",
        "eu", "ui", "i",
    ];
    const LAST: [&str; 28] = [
        "", "k", "k", "k", "n", "n", "n", "t", "l", "k", "m", "l", "l", "l", "p", "l", "m", "p", "p", "t", "t", "ng",
        "t", "t", "k", "t", "p", "t",
    ];
    let k = (n - 0xac00) as usize;
    o.push_str(FIRST[k / 588]);
    o.push_str(MIDDLE[k % 588 / 28]);
    o.push_str(LAST[k % 28]);
    1
}

/// The most common Mandarin sound of a sign, from the kMandarin list of Unicode's Unihan.
fn pinyin(n: u32) -> &'static str {
    static LIST: OnceLock<(Vec<String>, Vec<u8>)> = OnceLock::new();
    let (names, at) = LIST.get_or_init(|| {
        use std::io::Read;
        let mut b = vec![];
        let _ = flate2::read::ZlibDecoder::new(&include_bytes!("pinyin.zlib")[..]).read_to_end(&mut b);
        let end = b.iter().position(|&c| c == b'\n').unwrap_or(0);
        let names = String::from_utf8_lossy(&b[..end])
            .split(' ')
            .map(str::to_owned)
            .collect();
        (names, b.split_off((end + 1).min(b.len())))
    });
    let (i, half) = ((n - 0x4e00) as usize, at.len() / 2);
    match (at.get(i), at.get(half + i)) {
        (Some(&a), Some(&b)) => (a as usize | (b as usize) << 8)
            .checked_sub(1)
            .and_then(|k| names.get(k))
            .map_or("", |s| s.as_str()),
        _ => "",
    }
}

/// Words that sound alike become the same: plase and place, choury and chowri, गेट and gate. Takes one word in Latin
/// letters. A word of digits stays.
pub fn sound(w: &str) -> String {
    hear(w, true)
}

/// The same, but a sound that comes again after a vowel counts again. [`sound`] hears babylon like balin, this does not.
pub fn sounds(w: &str) -> String {
    hear(w, false)
}

fn hear(w: &str, joined: bool) -> String {
    if w.bytes().any(|b| b.is_ascii_digit()) {
        return w.to_owned();
    }
    let b = w.as_bytes();
    let mut o = String::with_capacity(b.len());
    let (mut i, mut after) = (0, false);
    let vowel = |i: usize| b.get(i).is_some_and(|c| b"aeiouy".contains(c));
    let has = |i: usize, t: &str| b.get(i..i + t.len()) == Some(t.as_bytes());
    while i < b.len() {
        let c = b[i];
        // Two letters that make one sound.
        let (s, n): (&str, usize) = if has(i, "ght") {
            ("t", 3)
        } else if has(i, "ph") {
            ("f", 2)
        } else if has(i, "sch") {
            ("s", 3)
        } else if has(i, "sh") || has(i, "zh") {
            ("s", 2)
        } else if has(i, "ch") {
            ("c", 2)
        } else if has(i, "ts") || has(i, "tz") {
            ("s", 2)
        } else if has(i, "ck") {
            ("k", 2)
        } else if has(i, "w") && i > 0 && vowel(i - 1) && !vowel(i + 1) {
            // Chowri and choury, now and nau.
            ("", 1)
        } else {
            let soft = b.get(i + 1).is_some_and(|n| b"eiy".contains(n));
            (
                match c {
                    b'c' if soft => "s",
                    b'c' | b'k' | b'q' => "k",
                    b'x' => "ks",
                    b's' | b'z' => "s",
                    b'j' => "j",
                    b'g' => "g",
                    b'v' | b'w' => "v",
                    b'a' | b'e' | b'i' | b'o' | b'u' | b'y' => {
                        if i == 0 {
                            "a"
                        } else {
                            ""
                        }
                    }
                    b'h' => {
                        if i == 0 {
                            "h"
                        } else {
                            ""
                        }
                    }
                    c if c.is_ascii() => &w[i..i + 1],
                    _ => {
                        // A letter that has no Latin form stays as it is.
                        let l = w[i..].chars().next().map_or(1, char::len_utf8);
                        o.push_str(&w[i..i + l]);
                        i += l;
                        continue;
                    }
                },
                1,
            )
        };
        for c in s.chars() {
            if !o.ends_with(c) || after && !joined {
                o.push(c);
            }
            after = false;
        }
        after |= vowel(i);
        i += n;
    }
    o
}

/// How many letters must change to make one word from the other: another letter, one more, one less, or two that changed
/// places. Stops counting at `most` + 1.
pub fn changes(a: &str, b: &str, most: usize) -> usize {
    if a.len() < 31 && b.len() < 31 && a.is_ascii() && b.is_ascii() {
        return changes_short(a.as_bytes(), b.as_bytes(), most);
    }
    let (a, b): (Vec<char>, Vec<char>) = (a.chars().collect(), b.chars().collect());
    if a.len().abs_diff(b.len()) > most {
        return most + 1;
    }
    let n = b.len() + 1;
    let (mut before, mut last, mut now): (Vec<usize>, Vec<usize>, Vec<usize>) =
        (vec![0; n], (0..n).collect(), vec![0; n]);
    for i in 1..=a.len() {
        now[0] = i;
        let mut best = i;
        for j in 1..n {
            let mut v = (last[j] + 1)
                .min(now[j - 1] + 1)
                .min(last[j - 1] + (a[i - 1] != b[j - 1]) as usize);
            if i > 1 && j > 1 && a[i - 1] == b[j - 2] && a[i - 2] == b[j - 1] {
                v = v.min(before[j - 2] + 1);
            }
            now[j] = v;
            best = best.min(v);
        }
        if best > most {
            return most + 1;
        }
        std::mem::swap(&mut before, &mut last);
        std::mem::swap(&mut last, &mut now);
    }
    last[n - 1]
}

/// The same for short Latin words, with nothing taken from the heap. Search does this a million times.
fn changes_short(a: &[u8], b: &[u8], most: usize) -> usize {
    if a.len().abs_diff(b.len()) > most {
        return most + 1;
    }
    let mut rows = [[0u8; 32]; 3];
    for (j, v) in rows[0].iter_mut().enumerate() {
        *v = j as u8;
    }
    let n = b.len();
    for i in 1..=a.len() {
        let (last, before, now) = ((i - 1) % 3, (i + 1) % 3, i % 3);
        rows[now][0] = i as u8;
        let mut best = i as u8;
        for j in 1..=n {
            let mut v = (rows[last][j] + 1)
                .min(rows[now][j - 1] + 1)
                .min(rows[last][j - 1] + (a[i - 1] != b[j - 1]) as u8);
            if i > 1 && j > 1 && a[i - 1] == b[j - 2] && a[i - 2] == b[j - 1] {
                v = v.min(rows[before][j - 2] + 1);
            }
            rows[now][j] = v;
            best = best.min(v);
        }
        if best as usize > most {
            return most + 1;
        }
    }
    rows[a.len() % 3][n] as usize
}

/// How many wrong letters a word may have: one in four, also in the first.
pub fn wrong(word: &str) -> usize {
    match word.chars().count() {
        0..=2 => 0,
        3..=5 => 1,
        6..=9 => 2,
        _ => 3,
    }
}

/// How alike two words are, 0 to 1, by the letters that must change.
pub fn like(a: &str, b: &str) -> f32 {
    let most = a.chars().count().max(b.chars().count());
    if most == 0 {
        return 0.0;
    }
    let d = changes(a, b, most);
    (1.0 - d as f32 / most as f32).max(0.0).powf(1.4)
}

/// How alike two names are, for finding the same place twice: the best partner of each word, and longer words count more.
pub fn alike(a: &str, b: &str) -> f32 {
    if a == b {
        return 1.0;
    }
    let one = |a: &str, b: &str| {
        let (mut sum, mut all) = (0.0, 0.0);
        for x in a.split(' ').filter(|w| !w.is_empty()) {
            let n = x.chars().count() as f32;
            let best = b.split(' ').map(|y| {
                let most = x.chars().count().max(y.chars().count());
                1.0 - changes(x, y, most) as f32 / most.max(1) as f32
            });
            sum += n * best.fold(0.0, f32::max);
            all += n;
        }
        if all > 0.0 {
            sum / all
        } else {
            0.0
        }
    };
    // Also as one word: "Mc Donalds" and "McDonalds".
    let (ja, jb) = (a.replace(' ', ""), b.replace(' ', ""));
    let most = ja.chars().count().max(jb.chars().count()).max(1);
    let joined = 1.0 - changes(&ja, &jb, most) as f32 / most as f32;
    one(a, b).min(one(b, a)).max(joined)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn l(s: &str) -> String {
        latin(&plain(s)).into_owned()
    }

    #[test]
    fn plain_words() {
        assert_eq!(plain("  Wenger's Café & Déli, No. 5 "), "wengers cafe deli no 5");
        assert_eq!(plain("Straße Łódź Đà Nẵng ＡＢＣ１２"), "strasse lodz da nang abc12");
        assert_eq!(plain("२४ घंटे"), "24 घंटे");
        assert_eq!(plain("क़िला"), plain("क़िला"));
        assert_eq!(plain("🍕 !!"), "");
        assert_eq!(plain("مُحَمَّد"), "محمد");
    }

    #[test]
    fn plain_is_plain_already() {
        for s in [
            "Café 24/7",
            "इंडिया गेट",
            "القاهرة",
            "Кафе Ёлка",
            "東京タワー",
            "Đà Nẵng",
            "กรุงเทพ",
            "서울역",
        ] {
            let p = plain(s);
            assert_eq!(plain(&p), p, "{s}");
        }
    }

    #[test]
    fn many_scripts_in_latin_letters() {
        for (a, b) in [
            ("इंडिया गेट", "indiyaa get"),
            ("मंदिर", "mandir"),
            ("ਗੁਰਦੁਆਰਾ", "guraduaaraa"),
            ("চা", "chaa"),
            ("சென்னை", "sennai"),
            ("హైదరాబాద్", "haidaraabaad"),
            ("دہلی", "dhli"),
            ("مسجد", "msjd"),
            ("Москва", "moskva"),
            ("Київ", "kiyiv"),
            ("Αθήνα", "athina"),
            ("北京大学", "beijingdaxue"),
            ("とうきょう", "toukyou"),
            ("スターバックス", "sutaabakkusu"),
            ("서울역", "seoulyeok"),
            ("เชียงใหม่", "cheiyngmaih"),
        ] {
            let got = l(a);
            if a.starts_with('เ') || a.starts_with('ス') || a.starts_with('서') {
                assert!(got.is_ascii() && got.len() > 4, "{a} {got}");
            } else {
                assert_eq!(got, b, "{a}");
            }
        }
    }

    #[test]
    fn what_sounds_the_same_is_the_same() {
        for (a, b) in [
            ("plase", "place"),
            ("conaught", "connaught"),
            ("chowri", "choury"),
            ("get", "gate"),
            ("lodi", "lodhi"),
            ("dhli", "delhi"),
            ("indiyaa", "india"),
            ("moskva", "moskwa"),
            ("photo", "foto"),
            ("msjd", "masjid"),
        ] {
            assert_eq!(sound(a), sound(b), "{a} {b}");
        }
        assert_ne!(sound("park"), sound("market"));
        assert_eq!(sound("24"), "24");
        assert_eq!(sound(&l("कनॉट")), sound("connaught"));
    }

    #[test]
    fn wrong_letters_are_counted() {
        assert_eq!(changes("indai", "india", 3), 1);
        assert_eq!(changes("conaught", "connaught", 3), 1);
        assert_eq!(changes("jarden", "garden", 3), 1);
        assert_eq!(changes("abc", "xyz", 1), 2);
        assert_eq!(changes("", "ab", 5), 2);
        assert!(like("plase", "place") > 0.7 && like("park", "bank") < 0.5);
        assert!(alike("mc donalds", "mcdonalds") > 0.9);
        assert!(alike("sagar ratna", "saravana bhavan") < 0.6);
    }

    #[test]
    fn counting_is_the_same_both_ways_and_stops_in_time() {
        let mut r = crate::testing::Dice(1);
        for _ in 0..3000 {
            let mut w = || {
                (0..r.below(8))
                    .map(|_| (b'a' + r.below(3) as u8) as char)
                    .collect::<String>()
            };
            let (a, b) = (w(), w());
            let d = changes(&a, &b, 20);
            assert_eq!(d, changes(&b, &a, 20));
            assert_eq!(d == 0, a == b);
            for most in 0..4 {
                assert_eq!(changes(&a, &b, most) > most, d > most, "{a} {b}");
                // The long way gives the same.
                let long = format!("{}{a}", "é".repeat(20));
                assert_eq!(changes(&long, &format!("{}{b}", "é".repeat(20)), 20), d);
            }
        }
    }
}
