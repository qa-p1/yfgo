//! The words of a file: a booking as a PDF, a pass for a wallet, a page or a mail. Only the words, for `lib/trips/bookings.dart` to read.
use super::zip::Zip;
use crate::{Error, Result};

/// Everything readable in a file. Words that stand on one line stay on one line. A file without words, such as a scanned page, gives an
/// empty text.
pub fn words(data: &[u8], name: &str) -> Result<String> {
    if data.starts_with(b"%PDF") || find(data.get(..1024).unwrap_or(data), b"%PDF").is_some() {
        return pdf(data);
    }
    if data.starts_with(b"PK") {
        return pass(data);
    }
    let text = String::from_utf8_lossy(data);
    let end = name.rsplit('.').next().unwrap_or("").to_lowercase();
    if end == "eml" {
        return Ok(mail(&text));
    }
    if end == "html" || end == "htm" || text.trim_start().starts_with('<') {
        return Ok(plain(&text));
    }
    Ok(text.into_owned())
}

fn find(data: &[u8], what: &[u8]) -> Option<usize> {
    data.windows(what.len()).position(|w| w == what)
}

/// The library stops hard on some files that are not quite right, so it runs where that ends nothing else.
fn pdf(data: &[u8]) -> Result<String> {
    let out = std::panic::catch_unwind(|| pdf_extract::extract_text_from_mem(data));
    match out {
        Ok(Ok(t)) => Ok(t),
        _ => Err(Error::Broken("pdf".into())),
    }
}

/// A pass of Apple Wallet: a packed folder with `pass.json`. Each field is a line "label: value".
fn pass(data: &[u8]) -> Result<String> {
    let json = Zip::open(data)?.read("pass.json", 4 << 20)?;
    let v: serde_json::Value = serde_json::from_slice(&json).map_err(|e| Error::Broken(e.to_string()))?;
    let mut out = String::new();
    let mut line = |a: &str, b: &serde_json::Value| {
        let b = match b {
            serde_json::Value::String(s) => s.clone(),
            serde_json::Value::Number(n) => n.to_string(),
            _ => return,
        };
        if !b.is_empty() {
            out.push_str(if a.is_empty() { "note" } else { a });
            out.push_str(": ");
            out.push_str(&b);
            out.push('\n');
        }
    };
    for (key, word) in [
        ("organizationName", "from"),
        ("description", "about"),
        ("relevantDate", "date"),
    ] {
        line(word, &v[key]);
    }
    for kind in ["boardingPass", "eventTicket", "generic", "coupon", "storeCard"] {
        if !v[kind].is_object() {
            continue;
        }
        line("kind", &serde_json::Value::String(kind.into()));
        line("transit", &v[kind]["transitType"]);
        for part in [
            "headerFields",
            "primaryFields",
            "secondaryFields",
            "auxiliaryFields",
            "backFields",
        ] {
            for f in v[kind][part].as_array().into_iter().flatten() {
                let label = f["label"].as_str().unwrap_or(f["key"].as_str().unwrap_or(""));
                line(label, &f["value"]);
            }
        }
    }
    line("code", &v["barcodes"][0]["message"]);
    line("code", &v["barcode"]["message"]);
    Ok(out)
}

/// The readable part of a mail: its subject, and its text or its page.
fn mail(t: &str) -> String {
    let t = t.replace("\r\n", "\n");
    let mut out = String::new();
    if let Some(s) = t.lines().find(|l| l.to_lowercase().starts_with("subject:")) {
        out.push_str(s.get(8..).unwrap_or("").trim());
        out.push('\n');
    }
    // Each part has its own head, and says how it is packed.
    let mark = t.find("boundary=").and_then(|i| {
        let rest = t.get(i + 9..)?;
        let m: String = rest
            .trim_start_matches('"')
            .chars()
            .take_while(|c| !matches!(c, '"' | ';' | '\n'))
            .collect();
        (!m.is_empty()).then_some(m)
    });
    let parts: Vec<&str> = match &mark {
        Some(m) => t.split(m.as_str()).collect(),
        None => vec![&t],
    };
    for p in parts {
        let Some((head, body)) = p.split_once("\n\n") else {
            continue;
        };
        let head = head.to_lowercase();
        if mark.is_some() && !head.contains("content-type: text/") {
            continue;
        }
        let body = if head.contains("quoted-printable") {
            quoted(body)
        } else if head.contains("base64") {
            String::from_utf8_lossy(&base64(body)).into_owned()
        } else {
            body.to_string()
        };
        out.push_str(&if head.contains("text/html") { plain(&body) } else { body });
        out.push('\n');
    }
    out
}

fn quoted(t: &str) -> String {
    let t = t.replace("=\n", "");
    let b = t.as_bytes();
    let (mut out, mut i) = (Vec::with_capacity(b.len()), 0);
    while i < b.len() {
        let hex = t.get(i + 1..i + 3).and_then(|h| u8::from_str_radix(h, 16).ok());
        match (b[i], hex) {
            (b'=', Some(c)) => {
                out.push(c);
                i += 3;
            }
            (c, _) => {
                out.push(c);
                i += 1;
            }
        }
    }
    String::from_utf8_lossy(&out).into_owned()
}

fn base64(t: &str) -> Vec<u8> {
    let (mut out, mut bits, mut n) = (Vec::new(), 0u32, 0);
    for c in t.bytes() {
        let v = match c {
            b'A'..=b'Z' => c - b'A',
            b'a'..=b'z' => c - b'a' + 26,
            b'0'..=b'9' => c - b'0' + 52,
            b'+' => 62,
            b'/' => 63,
            b'=' | b'-' => break,
            _ => continue,
        };
        bits = (bits << 6) | u32::from(v);
        n += 6;
        if n >= 8 {
            n -= 8;
            out.push((bits >> n) as u8);
            bits &= (1 << n) - 1;
        }
    }
    out
}

/// A page without its marks. What stands in one row of a table stays in one line.
fn plain(t: &str) -> String {
    let mut out = String::with_capacity(t.len() / 2);
    let mut rest = t;
    while let Some(i) = rest.find('<') {
        out.push_str(rest.get(..i).unwrap_or(""));
        let after = rest.get(i + 1..).unwrap_or("");
        let tag: String = after
            .chars()
            .take_while(|c| c.is_ascii_alphanumeric() || *c == '/')
            .collect::<String>()
            .to_lowercase();
        if tag == "style" || tag == "script" || tag == "head" {
            let end = format!("</{tag}");
            rest = after
                .to_lowercase()
                .find(&end)
                .and_then(|j| after.get(j..))
                .unwrap_or("");
            if rest.is_empty() {
                break;
            }
            rest = rest.find('>').and_then(|j| rest.get(j + 1..)).unwrap_or("");
            continue;
        }
        out.push_str(match tag.as_str() {
            "br" | "br/" | "/p" | "/tr" | "/div" | "/li" | "/h1" | "/h2" | "/h3" | "/table" => "\n",
            _ => " ",
        });
        rest = after.find('>').and_then(|j| after.get(j + 1..)).unwrap_or("");
    }
    out.push_str(rest);
    let out = out
        .replace("&nbsp;", " ")
        .replace("&amp;", "&")
        .replace("&lt;", "<")
        .replace("&gt;", ">")
        .replace("&quot;", "\"")
        .replace("&#39;", "'");
    let lines = out.lines().map(|l| l.split_whitespace().collect::<Vec<_>>().join(" "));
    lines.filter(|l| !l.is_empty()).collect::<Vec<_>>().join("\n")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_page_and_a_mail_become_words() {
        let page = "<html><head><title>x</title></head><style>p{}</style><p>Check-in</p><table><tr><td>Fri</td><td>25 Dec</td></tr></table>&amp; more";
        assert_eq!(
            words(page.as_bytes(), "a.html").unwrap(),
            "Check-in\nFri 25 Dec\n& more"
        );
        let mail = "Subject: Your stay\r\nContent-Type: multipart/alternative; boundary=\"XX\"\r\n\r\n--XX\r\nContent-Type: text/plain; charset=utf-8\r\n\
                    Content-Transfer-Encoding: quoted-printable\r\n\r\nH=C3=B4tel du Nord, 25=\r\n Dec\r\n--XX\r\nContent-Type: image/png\r\n\r\nnoise\r\n--XX--";
        let t = words(mail.as_bytes(), "a.eml").unwrap();
        assert!(
            t.contains("Your stay") && t.contains("Hôtel du Nord, 25 Dec") && !t.contains("noise"),
            "{t}"
        );
        assert_eq!(base64("SGVs\nbG8h"), b"Hello!");
    }

    #[test]
    fn a_broken_pdf_is_said_and_ends_nothing() {
        assert!(words(b"%PDF-1.4 nothing here", "a.pdf").is_err());
    }
}
