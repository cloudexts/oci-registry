use core::time::Duration;
use std::time::SystemTime;

use actix_web::body::SizedStream;
use bytes::Bytes;
use clap::Subcommand;
use compact_str::format_compact;
use dkregistry::mediatypes::MediaTypes;
use futures::stream::BoxStream;
use futures::stream::TryStream;
use futures::stream::TryStreamExt;
use serde::Deserialize;
use serde::Serialize;

mod error;
pub mod filesystem;

pub use error::Error;

#[derive(Clone, Debug, Subcommand)]
pub enum StorageConfig {
	Filesystem(filesystem::Config)
}

impl StorageConfig {
	pub fn repository(&self) -> Repository {
		match self {
			Self::Filesystem(config) => Repository { inner: config.repository() }
		}
	}
}

#[derive(Clone)]
pub struct Repository {
	inner: filesystem::Repository
}

pub struct ReadStream {
	length: u64,
	inner: BoxStream<'static, Result<Bytes, std::io::Error>>
}

impl ReadStream {
	pub fn new(length: u64, inner: BoxStream<'static, Result<Bytes, std::io::Error>>) -> Self {
		Self { length, inner }
	}

	pub fn length(&self) -> u64 {
		self.length
	}

	pub fn into_inner(self) -> BoxStream<'static, Result<Bytes, std::io::Error>> {
		self.inner
	}
}

impl From<ReadStream> for SizedStream<BoxStream<'static, Result<Bytes, Box<dyn std::error::Error + 'static>>>> {
	fn from(stream: ReadStream) -> Self {
		SizedStream::new(stream.length, Box::pin(stream.inner.err_into()))
	}
}

impl Repository {
	pub async fn read(&self, object: &str, invalidation: Duration) -> Result<ReadStream, Error> {
		self.inner.read(object.into(), invalidation).await
	}

	pub async fn write<S, E>(&self, object: &str, reader: S, _length: i64) -> Result<(), Error>
	where
		S: TryStream<Ok = Bytes, Error = E> + Unpin + Send + 'static,
		E: std::error::Error + From<std::io::Error> + Send + Sync + 'static,
		Error: From<E>
	{
		self.inner.write(object.into(), reader).await
	}

	pub async fn delete(&self, object: &str) -> Result<(), Error> {
		self.inner.delete(std::path::Path::new(object)).await?;
		Ok(())
	}

	pub async fn delete_old_blobs(&self, older_than: SystemTime) -> Result<usize, Error> {
		self.inner.delete_old_files(older_than, "blobs".as_ref()).await
	}

	pub async fn delete_old_manifests(&self, ns: &str, older_than: SystemTime) -> Result<usize, Error> {
		let prefix = format_compact!("manifests/{ns}");
		self.inner.delete_old_files(older_than, camino::Utf8Path::new(prefix.as_str())).await
	}
}

#[derive(Debug, Deserialize, Serialize)]
pub struct Manifest {
	pub manifest: Bytes,
	pub media_type: MediaTypes,
	pub digest: Option<String>
}

impl Manifest {
	pub fn new(manifest: Bytes, media_type: MediaTypes, digest: Option<String>) -> Self {
		Self { manifest, media_type, digest }
	}
}
