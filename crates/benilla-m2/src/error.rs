//! The crate's parse error type.

/// M2 parse error.
#[derive(Debug)]
pub enum Error {
    NotMd20,
    NotSkin,
    UnsupportedVersion(u32),
    Truncated,
}
impl std::fmt::Display for Error {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Error::NotMd20 => write!(f, "not an MD20 model"),
            Error::NotSkin => write!(f, "not a SKIN profile"),
            Error::UnsupportedVersion(v) => {
                write!(f, "unsupported M2 version {v} (expected 256..=264)")
            }
            Error::Truncated => write!(f, "truncated M2"),
        }
    }
}
impl std::error::Error for Error {}
pub(crate) type Result<T> = std::result::Result<T, Error>;

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Cursor;

    fn parse_error(bytes: &[u8], context: &str) -> Error {
        crate::parse_m2(&mut Cursor::new(bytes))
            .err()
            .unwrap_or_else(|| panic!("{context}"))
    }

    /// The diagnostics the client surfaces at the two parse entry points, not just their enum
    /// variants: a truncated model, a version outside the supported range, and a payload that is
    /// not a SKIN profile each name the failure.
    #[test]
    fn m2_parse_errors_name_the_failure() {
        let mut truncated = Vec::new();
        truncated.extend_from_slice(b"MD20");
        truncated.extend_from_slice(&256u32.to_le_bytes());
        assert_eq!(
            parse_error(&truncated, "a header with no array table must fail").to_string(),
            "truncated M2"
        );

        let mut future = Vec::new();
        future.extend_from_slice(b"MD20");
        future.extend_from_slice(&300u32.to_le_bytes());
        assert_eq!(
            parse_error(&future, "a version past the gate must fail").to_string(),
            "unsupported M2 version 300 (expected 256..=264)"
        );

        let mut not_md20 = b"MD21".to_vec();
        not_md20.resize(8, 0);
        assert_eq!(
            parse_error(&not_md20, "a foreign magic must fail").to_string(),
            "not an MD20 model"
        );

        let mut not_skin = vec![0u8; 48];
        not_skin[0..4].copy_from_slice(b"MD20");
        assert_eq!(
            crate::parse_external_skin(&not_skin)
                .err()
                .expect("a non-SKIN payload must fail")
                .to_string(),
            "not a SKIN profile"
        );
    }
}
