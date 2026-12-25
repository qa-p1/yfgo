//! Sealed messages between people who know the same secret: where I am, a drawing, a list. A public relay only passes them on. It
//! sees no name, no place and no key: a random number for the room, a random number for the writer, and bytes.
//!
//! Outside it is an event of Nostr (NIP-01, NIP-78, with an end as in NIP-40): of each writer in a room only the newest is kept,
//! so whoever opens the link later still sees the last word.
use aes_gcm::aead::Aead;
use aes_gcm::{Aes256Gcm, KeyInit, Nonce};
use k256::schnorr::{Signature, SigningKey, VerifyingKey};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};

/// "Application data", of which a relay keeps the newest one of each writer and room.
pub const KIND: u32 = 30078;

const LETTERS: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";

/// Base64 for links, without the signs at the end.
pub fn text64(b: &[u8]) -> String {
    let mut o = String::with_capacity(b.len() * 4 / 3 + 3);
    for c in b.chunks(3) {
        let n = c
            .iter()
            .enumerate()
            .fold(0u32, |n, (i, x)| n | u32::from(*x) << (16 - 8 * i));
        for i in 0..=c.len() {
            o.push(char::from(LETTERS[(n >> (18 - 6 * i) & 63) as usize]));
        }
    }
    o
}

pub fn bytes64(s: &str) -> Option<Vec<u8>> {
    let mut o = Vec::with_capacity(s.len() * 3 / 4);
    let (mut n, mut bits) = (0u32, 0);
    for c in s.trim_end_matches('=').bytes() {
        let c = match c {
            b'+' => b'-',
            b'/' => b'_',
            c => c,
        };
        n = n << 6 | LETTERS.iter().position(|l| *l == c)? as u32;
        bits += 6;
        if bits >= 8 {
            bits -= 8;
            o.push((n >> bits & 255) as u8);
        }
    }
    Some(o)
}

fn hex(b: &[u8]) -> String {
    b.iter().map(|x| format!("{x:02x}")).collect()
}

fn unhex(s: &str) -> Option<Vec<u8>> {
    (s.len().is_multiple_of(2) && s.is_ascii()).then(|| {
        (0..s.len())
            .step_by(2)
            .map(|i| u8::from_str_radix(&s[i..i + 2], 16).ok())
            .collect()
    })?
}

fn hash(parts: &[&[u8]]) -> [u8; 32] {
    let mut h = Sha256::new();
    parts.iter().for_each(|p| h.update(p));
    h.finalize().into()
}

/// A place where people with the same secret meet.
pub struct Room {
    key: Aes256Gcm,
    tag: String,
}

/// What somebody said.
#[derive(Debug, PartialEq, Eq)]
pub struct Heard {
    pub author: String,
    /// Unix seconds.
    pub at: i64,
    pub text: String,
}

impl Room {
    /// None when it is no secret: at least 16 bytes.
    pub fn new(secret: &[u8]) -> Option<Self> {
        (secret.len() >= 16).then(|| Self {
            key: Aes256Gcm::new(&hash(&[b"yfgo key 1", secret]).into()),
            tag: hex(&hash(&[b"yfgo room 1", secret])[..16]),
        })
    }

    /// The name of the room on a relay.
    pub fn tag(&self) -> &str {
        &self.tag
    }

    /// Seals and signs. `writer`: 32 random bytes that stay the same for this person in this room. `dice`: 44 new random bytes
    /// for each message. After `until` a relay throws it away.
    pub fn write(&self, writer: &[u8], dice: &[u8], at: i64, until: i64, text: &str) -> Option<String> {
        let key = SigningKey::from_bytes(writer).ok()?;
        let (nonce, aux) = (dice.get(..12)?, <[u8; 32]>::try_from(dice.get(12..44)?).ok()?);
        let mut body = nonce.to_vec();
        body.extend(self.key.encrypt(Nonce::from_slice(nonce), text.as_bytes()).ok()?);
        let (author, content) = (hex(&key.verifying_key().to_bytes()), text64(&body));
        let tags = json!([["d", self.tag], ["expiration", until.to_string()]]);
        let id = hash(&[json!([0, author, at, KIND, tags, content]).to_string().as_bytes()]);
        let sig = key.sign_raw(&id, &aux).ok()?;
        Some(
            json!({"id": hex(&id), "pubkey": author, "created_at": at, "kind": KIND, "tags": tags, "content": content, "sig": hex(&sig.to_bytes())})
                .to_string(),
        )
    }

    /// None for everything that is not from somebody with the secret, or that was changed on the way.
    pub fn read(&self, event: &str) -> Option<Heard> {
        let e: Value = serde_json::from_str(event).ok()?;
        let (author, at, content) = (e["pubkey"].as_str()?, e["created_at"].as_i64()?, e["content"].as_str()?);
        if e["kind"].as_u64()? != u64::from(KIND)
            || !e["tags"].as_array()?.iter().any(|t| t[0] == "d" && t[1] == self.tag)
        {
            return None;
        }
        let id = hash(&[json!([0, author, at, KIND, e["tags"], content]).to_string().as_bytes()]);
        let key = VerifyingKey::from_bytes(&unhex(author)?).ok()?;
        key.verify_raw(&id, &Signature::try_from(unhex(e["sig"].as_str()?)?.as_slice()).ok()?)
            .ok()?;
        let body = bytes64(content)?;
        let text = self
            .key
            .decrypt(Nonce::from_slice(body.get(..12)?), body.get(12..)?)
            .ok()?;
        Some(Heard {
            author: author.to_owned(),
            at,
            text: String::from_utf8(text).ok()?,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn dice(n: u8) -> Vec<u8> {
        (0..44).map(|i| i * 3 + n).collect()
    }

    #[test]
    fn whoever_has_the_secret_reads_it_and_nobody_else() {
        let (a, b) = (Room::new(&[7; 16]).unwrap(), Room::new(&[7; 16]).unwrap());
        let e = a
            .write(
                &[9; 32],
                &dice(1),
                1_700_000_000,
                1_700_003_600,
                "{\"name\":\"Asha 🌼\"}",
            )
            .unwrap();
        let h = b.read(&e).unwrap();
        assert_eq!((h.at, h.text.as_str()), (1_700_000_000, "{\"name\":\"Asha 🌼\"}"));
        assert!(Room::new(&[8; 16]).unwrap().read(&e).is_none());
        assert!(!e.contains("Asha"));
        assert!(Room::new(&[1; 8]).is_none());
        // The same writer is known again, another one is not the same.
        let again = b.read(&a.write(&[9; 32], &dice(2), 1, 2, "x").unwrap()).unwrap();
        assert_eq!(again.author, h.author);
        assert_ne!(
            b.read(&a.write(&[10; 32], &dice(3), 1, 2, "x").unwrap())
                .unwrap()
                .author,
            h.author
        );
    }

    #[test]
    fn a_relay_that_changes_something_is_not_believed() {
        let r = Room::new(&[7; 16]).unwrap();
        let e = r
            .write(&[9; 32], &dice(1), 1_700_000_000, 1_700_003_600, "here")
            .unwrap();
        for (from, to) in [
            ("1700000000", "1700000001"),
            ("\"content\":\"", "\"content\":\"A"),
            ("30078", "30079"),
            ("\"sig\":\"", "\"sig\":\"0"),
        ] {
            let bad = e.replacen(from, to, 1);
            assert_ne!(bad, e);
            assert!(r.read(&bad).is_none(), "{from}");
        }
        for bad in ["", "7", "{}", "[]", "{\"pubkey\":1}", &e[..e.len() - 9]] {
            assert!(r.read(bad).is_none());
        }
    }

    #[test]
    fn letters_for_links_and_back() {
        for n in 0..70 {
            let b: Vec<u8> = (0..n).map(|i| (i * 37 + n) as u8).collect();
            assert_eq!(bytes64(&text64(&b)).unwrap(), b);
        }
        assert_eq!(text64(&[255, 254, 253]), "__79");
        assert!(bytes64("a b").is_none());
        assert!(unhex("zz").is_none() && unhex("abc").is_none());
    }
}
