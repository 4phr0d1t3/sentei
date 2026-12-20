//! A photo's identifier in 16 bytes.

/// What identifies a photo in the files.
///
/// `PhotoKit` gives each photo a text like
/// `B84E8479-475C-4727-A4A4-B77AA9980897/L0/001`: the UUID at its start is
/// the key. Any other text (Apple does not promise the format) becomes its
/// 128-bit FNV-1a hash.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub struct Key(pub [u8; 16]);

impl Key {
    #[must_use]
    pub fn of(id: &str) -> Self {
        Self(uuid(id).unwrap_or_else(|| fnv1a(id.as_bytes()).to_le_bytes()))
    }
}

/// The UUID `id` starts with, if it is followed by `/` or nothing.
fn uuid(id: &str) -> Option<[u8; 16]> {
    let (head, rest) = id.as_bytes().split_first_chunk::<36>()?;
    if !rest.is_empty() && rest[0] != b'/' {
        return None;
    }
    let mut out = [0u8; 16];
    let mut digits = 0;
    for (i, &c) in head.iter().enumerate() {
        if matches!(i, 8 | 13 | 18 | 23) {
            if c != b'-' {
                return None;
            }
            continue;
        }
        let value = match c {
            b'0'..=b'9' => c - b'0',
            b'a'..=b'f' => c - b'a' + 10,
            b'A'..=b'F' => c - b'A' + 10,
            _ => return None,
        };
        out[digits / 2] = out[digits / 2] << 4 | value;
        digits += 1;
    }
    Some(out)
}

fn fnv1a(bytes: &[u8]) -> u128 {
    const BASIS: u128 = 0x6c62_272e_07bb_0142_62b8_2175_6295_c58d;
    const PRIME: u128 = 0x0000_0000_0100_0000_0000_0000_0000_013b;
    bytes
        .iter()
        .fold(BASIS, |hash, &b| (hash ^ u128::from(b)).wrapping_mul(PRIME))
}

#[cfg(test)]
mod tests {
    use super::*;

    const ID: &str = "B84E8479-475C-4727-A4A4-B77AA9980897/L0/001";

    #[test]
    fn the_uuid_is_the_key() {
        let key = Key::of(ID);
        assert_eq!(key.0[..4], [0xB8, 0x4E, 0x84, 0x79]);
        assert_eq!(key.0[15], 0x97);
        assert_eq!(Key::of(&ID.to_lowercase()), key);
        assert_eq!(Key::of(&ID[..36]), key);
    }

    #[test]
    fn any_other_text_is_hashed() {
        // The published value for an empty text.
        assert_eq!(fnv1a(b""), 0x6c62_272e_07bb_0142_62b8_2175_6295_c58d);
        assert_ne!(Key::of("a"), Key::of("b"));
        // Longer than a UUID without the slash, and with a bad digit.
        assert_ne!(Key::of(&ID.replace('/', "x")), Key::of(ID));
        assert_ne!(Key::of(&ID.replace('B', "G")), Key::of(ID));
    }
}
