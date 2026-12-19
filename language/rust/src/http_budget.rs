use std::io::{self, Read};

pub(crate) const RESPONSE_LIMIT: u64 = 16 << 20;
pub(crate) const ERROR_LIMIT: u64 = 64 << 10;
pub(crate) const STREAM_LIMIT: u64 = 64 << 20;

#[cfg(any(feature = "http-ureq", test))]
pub(crate) struct BoundedReader<R> {
    inner: R,
    limit: u64,
    read: u64,
}

#[cfg(any(feature = "http-ureq", test))]
impl<R: Read> BoundedReader<R> {
    pub(crate) fn new(inner: R, limit: u64) -> Self {
        Self {
            inner,
            limit,
            read: 0,
        }
    }
}

#[cfg(any(feature = "http-ureq", test))]
impl<R: Read> Read for BoundedReader<R> {
    fn read(&mut self, buffer: &mut [u8]) -> io::Result<usize> {
        let remaining = self.limit.saturating_add(1).saturating_sub(self.read);
        if remaining == 0 {
            return Err(io::Error::new(
                io::ErrorKind::InvalidData,
                "provider stream exceeds size limit",
            ));
        }
        let length = buffer.len().min(remaining as usize);
        let count = self.inner.read(&mut buffer[..length])?;
        self.read = self.read.saturating_add(count as u64);
        if self.read > self.limit {
            return Err(io::Error::new(
                io::ErrorKind::InvalidData,
                "provider stream exceeds size limit",
            ));
        }
        Ok(count)
    }
}

pub(crate) fn read_bounded<R: Read>(reader: R, limit: u64) -> io::Result<Vec<u8>> {
    let mut output = Vec::new();
    reader.take(limit.saturating_add(1)).read_to_end(&mut output)?;
    if output.len() as u64 > limit {
        return Err(io::Error::new(
            io::ErrorKind::InvalidData,
            "provider response exceeds size limit",
        ));
    }
    Ok(output)
}

#[cfg(feature = "http-ureq")]
pub(crate) fn read_bounded_string<R: Read>(reader: R, limit: u64) -> io::Result<String> {
    let bytes = read_bounded(reader, limit)?;
    String::from_utf8(bytes)
        .map_err(|error| io::Error::new(io::ErrorKind::InvalidData, error))
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Cursor;

    #[test]
    fn accepts_exact_limit() {
        let bytes = read_bounded(Cursor::new(b"abcd"), 4).unwrap();
        assert_eq!(bytes, b"abcd");
    }

    #[test]
    fn rejects_one_byte_beyond_response_limit() {
        assert!(read_bounded(Cursor::new(b"abcde"), 4).is_err());
    }

    #[test]
    fn reader_rejects_one_byte_beyond_stream_limit() {
        let mut output = Vec::new();
        let result = BoundedReader::new(Cursor::new(b"abcde"), 4).read_to_end(&mut output);
        assert!(result.is_err());
    }
}
