//! Signing with a key that never leaves the device: ES256, as Mangrove reviews want it.
use crate::{Error, Result};
use p256::ecdsa::signature::Signer;
use p256::ecdsa::{Signature, SigningKey};
use p256::elliptic_curve::sec1::ToEncodedPoint;

/// The two halves of the public key (32 bytes each) of a secret of 32 random bytes.
pub fn public(secret: &[u8]) -> Result<(Vec<u8>, Vec<u8>)> {
    let p = key(secret)?.verifying_key().to_encoded_point(false);
    match (p.x(), p.y()) {
        (Some(x), Some(y)) => Ok((x.to_vec(), y.to_vec())),
        _ => Err(Error::Broken("this key has no public half".into())),
    }
}

/// 64 bytes, as a JWT has them. The same words with the same key always give the same bytes.
pub fn sign(secret: &[u8], words: &[u8]) -> Result<Vec<u8>> {
    let s: Signature = key(secret)?.sign(words);
    Ok(s.to_bytes().to_vec())
}

fn key(secret: &[u8]) -> Result<SigningKey> {
    SigningKey::from_slice(secret).map_err(|_| Error::Broken("this is no key".into()))
}

#[cfg(test)]
mod tests {
    use super::*;
    use p256::ecdsa::signature::Verifier;
    use p256::ecdsa::VerifyingKey;
    use p256::EncodedPoint;

    #[test]
    fn what_is_signed_can_be_checked_with_the_public_half() -> std::result::Result<(), Box<dyn std::error::Error>> {
        let secret = [7u8; 32];
        let (x, y) = public(&secret)?;
        let point = EncodedPoint::from_affine_coordinates(x.as_slice().into(), y.as_slice().into(), false);
        let check = VerifyingKey::from_encoded_point(&point)?;
        let s = Signature::from_slice(&sign(&secret, b"a review")?)?;
        assert!(check.verify(b"a review", &s).is_ok());
        assert!(check.verify(b"another", &s).is_err());
        assert_eq!(sign(&secret, b"a review")?, sign(&secret, b"a review")?);
        assert!(sign(&[0; 32], b"").is_err());
        assert!(public(b"short").is_err());
        Ok(())
    }
}
