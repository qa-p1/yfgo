//! A small reader for XML that goes through a file once and keeps nothing. It knows no entities but the five of XML and
//! numbers, so a file cannot blow itself up or ask for other files.
use crate::files::broken;
use crate::Result;
use std::borrow::Cow;

pub enum Event<'a> {
    /// A tag begins: its name without the part before `:`, and its attributes as they stand.
    Start(&'a str, Attributes<'a>),
    End(&'a str),
    Text(Cow<'a, str>),
}

#[derive(Clone, Copy)]
pub struct Attributes<'a>(&'a str);

impl<'a> Attributes<'a> {
    pub fn get(&self, name: &str) -> Option<Cow<'a, str>> {
        let mut s = self.0;
        loop {
            let (k, rest) = s.split_once('=')?;
            let rest = rest.trim_start();
            let quote = rest.chars().next().filter(|c| matches!(c, '"' | '\''))?;
            let (v, after) = rest[1..].split_once(quote)?;
            let k = k.trim();
            if k == name || k.rsplit(':').next() == Some(name) {
                return Some(plain(v));
            }
            s = after;
        }
    }
    pub fn number(&self, name: &str) -> Option<f64> {
        self.get(name)?.trim().parse().ok()
    }
}

/// Text in UTF-8, or in the old two byte form that some programs still write.
pub fn text_of(data: &[u8]) -> Cow<'_, str> {
    let two = |from: fn([u8; 2]) -> u16| {
        let l: Vec<u16> = data[2..]
            .as_chunks::<2>()
            .0
            .iter()
            .map(|b| from([b[0], b[1]]))
            .collect();
        Cow::Owned(String::from_utf16_lossy(&l))
    };
    match data.get(..2) {
        Some([0xff, 0xfe]) => two(u16::from_le_bytes),
        Some([0xfe, 0xff]) => two(u16::from_be_bytes),
        _ => String::from_utf8_lossy(data),
    }
}

/// Replaces `&amp;` and the like.
pub fn plain(s: &str) -> Cow<'_, str> {
    if !s.contains('&') {
        return Cow::Borrowed(s);
    }
    let mut out = String::with_capacity(s.len());
    let mut rest = s;
    while let Some(i) = rest.find('&') {
        out.push_str(&rest[..i]);
        rest = &rest[i..];
        let end = rest.bytes().take(12).position(|b| b == b';');
        let c = end.and_then(|e| match &rest[1..e] {
            "amp" => Some('&'),
            "lt" => Some('<'),
            "gt" => Some('>'),
            "quot" => Some('"'),
            "apos" => Some('\''),
            n => {
                let n = n.strip_prefix('#')?;
                let v = match n.strip_prefix(['x', 'X']) {
                    Some(h) => u32::from_str_radix(h, 16).ok()?,
                    None => n.parse().ok()?,
                };
                char::from_u32(v)
            }
        });
        match (c, end) {
            (Some(c), Some(e)) => {
                out.push(c);
                rest = &rest[e + 1..];
            }
            _ => {
                out.push('&');
                rest = &rest[1..];
            }
        }
    }
    out.push_str(rest);
    Cow::Owned(out)
}

/// Makes text safe inside a tag or an attribute.
pub fn safe(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    for c in s.chars() {
        match c {
            '&' => out.push_str("&amp;"),
            '<' => out.push_str("&lt;"),
            '>' => out.push_str("&gt;"),
            '"' => out.push_str("&quot;"),
            // Not allowed in XML at all.
            c if c.is_control() && !matches!(c, '\n' | '\t') => {}
            c => out.push(c),
        }
    }
    out
}

fn local(name: &str) -> &str {
    name.rsplit(':').next().unwrap_or(name)
}

/// Goes through the text. `on` gets the path of open tags, the innermost last, and what comes.
pub fn walk(s: &str, on: &mut dyn FnMut(&[&str], Event) -> Result<()>) -> Result<()> {
    let mut open: Vec<&str> = vec![];
    let mut rest = s;
    while let Some(i) = rest.find('<') {
        let text = &rest[..i];
        if !open.is_empty() && !text.trim().is_empty() {
            on(&open, Event::Text(plain(text)))?;
        }
        rest = &rest[i..];
        if let Some(r) = rest.strip_prefix("<!--") {
            rest = r.split_once("-->").ok_or_else(|| broken("a remark without an end"))?.1;
        } else if let Some(r) = rest.strip_prefix("<![CDATA[") {
            let (t, r) = r.split_once("]]>").ok_or_else(|| broken("a text without an end"))?;
            if !open.is_empty() && !t.is_empty() {
                on(&open, Event::Text(Cow::Borrowed(t)))?;
            }
            rest = r;
        } else if rest.starts_with("<?") || rest.starts_with("<!") {
            // A list of entities may hold tags in brackets. It is skipped, and nothing in it is used.
            let end = match (rest.find('>'), rest.find('[')) {
                (Some(e), Some(b)) if b < e && rest.starts_with("<!DOCTYPE") => rest
                    .find("]>")
                    .map(|e| e + 2)
                    .ok_or_else(|| broken("a list without an end"))?,
                (Some(e), _) => e + 1,
                _ => return Err(broken("a tag without an end")),
            };
            rest = &rest[end..];
        } else {
            let end = tag_end(rest).ok_or_else(|| broken("a tag without an end"))?;
            let tag = &rest[1..end];
            rest = &rest[end + 1..];
            if let Some(n) = tag.strip_prefix('/') {
                let n = local(n.trim());
                // Some programs forget to close a tag inside. Go up to the one that is meant.
                match open.iter().rposition(|o| *o == n) {
                    Some(i) => {
                        while open.len() > i {
                            if let Some(o) = open.pop() {
                                on(&open, Event::End(o))?;
                            }
                        }
                    }
                    None => return Err(broken("a tag ends that did not begin")),
                }
                continue;
            }
            let (tag, single) = match tag.strip_suffix('/') {
                Some(t) => (t, true),
                None => (tag, false),
            };
            let cut = tag.find(char::is_whitespace).unwrap_or(tag.len());
            let name = local(&tag[..cut]);
            if name.is_empty() {
                return Err(broken("a tag without a name"));
            }
            on(&open, Event::Start(name, Attributes(&tag[cut..])))?;
            if single {
                on(&open, Event::End(name))?;
            } else {
                if open.len() >= 200 {
                    return Err(broken("tags inside tags without an end"));
                }
                open.push(name);
            }
        }
    }
    if open.is_empty() {
        Ok(())
    } else {
        Err(broken("the file ends too early"))
    }
}

/// Where a tag ends: the first `>` that is not inside quotes.
fn tag_end(s: &str) -> Option<usize> {
    let mut quote = 0u8;
    for (i, b) in s.bytes().enumerate() {
        match b {
            b'"' | b'\'' if quote == 0 => quote = b,
            b if b == quote => quote = 0,
            b'>' if quote == 0 => return Some(i),
            _ => {}
        }
    }
    None
}
