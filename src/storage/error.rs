use arcerror::ArcError;

use crate::api::stream::DigestMismatchError;

#[derive(Debug, Clone, thiserror::Error)]
pub enum Error {
	#[error("I/O error: {0}")]
	Io(ArcError<std::io::Error>),
	#[error("Failed to parse datetime: {0}")]
	ParseTime(#[from] time::error::Parse),
	#[error("Object too old: {0}")]
	ObjectTooOld(humantime::Duration),
	#[error("Error reading from upstream: {0}")]
	Upstream(ArcError<dkregistry::errors::Error>),
	#[error("{0}")]
	DataCorrupt(#[from] DigestMismatchError)
}

impl From<std::io::Error> for Error {
	#[inline]
	fn from(inner: std::io::Error) -> Self {
		Self::Io(ArcError::from(inner))
	}
}

impl From<dkregistry::errors::Error> for Error {
	#[inline]
	fn from(inner: dkregistry::errors::Error) -> Self {
		Self::Upstream(ArcError::from(inner))
	}
}
