//! Reading ranges of a file on a server or on this machine. A server that ends a transfer too early is asked again from
//! there, so a long copy survives a bad line.
use crate::{fail, Result};
use std::fs::File;
use std::io::{Read, Seek, SeekFrom};
use std::sync::OnceLock;
use std::time::Duration;

/// How often one range is asked for before giving up.
const TRIES: u32 = 8;

pub fn agent() -> &'static ureq::Agent {
    static A: OnceLock<ureq::Agent> = OnceLock::new();
    A.get_or_init(|| {
        ureq::Agent::config_builder()
            .user_agent("yfgo-world/1.0 (+https://github.com/qa-p1/yfgo)")
            .timeout_connect(Some(Duration::from_secs(30)))
            .timeout_recv_response(Some(Duration::from_secs(120)))
            .http_status_as_error(false)
            .max_idle_connections_per_host(16)
            .build()
            .into()
    })
}

/// A file somewhere, by its address or its path.
#[derive(Clone, Debug)]
pub struct Far {
    pub name: String,
    pub size: u64,
    /// The mark of this version of the file, so that two halves are never of two versions.
    mark: Option<String>,
}

fn is_web(name: &str) -> bool {
    name.starts_with("http://") || name.starts_with("https://")
}

/// Milliseconds before the second try. Tests set it lower.
fn first_wait() -> u64 {
    static W: OnceLock<u64> = OnceLock::new();
    *W.get_or_init(|| {
        std::env::var("YFGO_WAIT")
            .ok()
            .and_then(|w| w.parse().ok())
            .unwrap_or(1000)
    })
}

/// Runs something until it works, with longer and longer breaks.
pub fn again<T>(what: &str, f: &mut dyn FnMut() -> Result<T>) -> Result<T> {
    let mut wait = Duration::from_millis(first_wait());
    let mut n = 0;
    loop {
        match f() {
            Ok(v) => return Ok(v),
            Err(e) if n + 1 >= TRIES => return Err(fail(format!("{what}: {e}"))),
            Err(e) => {
                eprintln!("{what}: {e}, once more in {} s", wait.as_secs());
                std::thread::sleep(wait);
                wait = (wait * 2).min(Duration::from_secs(60));
                n += 1;
            }
        }
    }
}

/// A whole file from its beginning, for a server that does not say how long it is.
pub fn whole(name: &str) -> Result<Box<dyn Read + Send + Sync>> {
    if !is_web(name) {
        return Ok(Box::new(File::open(name)?));
    }
    let r = agent().get(name).call()?;
    if r.status() != 200 {
        return Err(fail(format!("status {}", r.status())));
    }
    Ok(Box::new(r.into_body().into_reader()))
}

impl Far {
    pub fn open(name: &str) -> Result<Self> {
        if !is_web(name) {
            return Ok(Self {
                name: name.into(),
                size: std::fs::metadata(name).map_err(|e| fail(format!("{name}: {e}")))?.len(),
                mark: None,
            });
        }
        again(name, &mut || {
            // A range of one byte says the whole size, also where the server does not like HEAD.
            let r = agent().get(name).header("range", "bytes=0-0").call()?;
            if r.status() != 206 {
                return Err(fail(format!("status {}", r.status())));
            }
            let head = |k: &str| r.headers().get(k).and_then(|v| v.to_str().ok()).map(String::from);
            let size = head("content-range")
                .and_then(|v| v.rsplit('/').next()?.parse().ok())
                .ok_or_else(|| fail("the server does not say the size"))?;
            Ok(Self {
                name: name.into(),
                size,
                mark: head("etag").filter(|e| !e.starts_with("W/")),
            })
        })
    }

    /// Whether there is such a file.
    pub fn is_there(name: &str) -> bool {
        if !is_web(name) {
            return std::path::Path::new(name).exists();
        }
        matches!(agent().get(name).header("range", "bytes=0-0").call(), Ok(r) if r.status() == 206)
    }

    /// The bytes `from` to `to` (not included) as a stream.
    pub fn stream(&self, from: u64, to: u64) -> Stream {
        Stream {
            far: self.clone(),
            at: from,
            to: to.min(self.size).max(from),
            now: None,
            tries: 0,
        }
    }

    pub fn read(&self, from: u64, to: u64) -> Result<Vec<u8>> {
        let mut b = Vec::with_capacity((to.min(self.size).saturating_sub(from)) as usize);
        self.stream(from, to).read_to_end(&mut b)?;
        Ok(b)
    }

    fn connect(&self, from: u64, to: u64) -> Result<Box<dyn Read + Send + Sync>> {
        if !is_web(&self.name) {
            let mut f = File::open(&self.name)?;
            f.seek(SeekFrom::Start(from))?;
            return Ok(Box::new(f.take(to - from)));
        }
        let mut q = agent()
            .get(&self.name)
            .header("range", format!("bytes={from}-{}", to - 1));
        if let Some(m) = &self.mark {
            q = q.header("if-match", m);
        }
        let r = q.call()?;
        if r.status() != 206 {
            return Err(fail(format!("status {}", r.status())));
        }
        Ok(Box::new(r.into_body().into_reader()))
    }
}

impl yfgo_core::area::Source for Far {
    fn load(&mut self, from: u64, len: u64) -> yfgo_core::Result<Vec<u8>> {
        let b = self
            .read(from, from + len)
            .map_err(|e| yfgo_core::Error::File(e.to_string()))?;
        if b.len() as u64 != len {
            return Err(yfgo_core::Error::Broken("the file ends too early".into()));
        }
        Ok(b)
    }
}

pub struct Stream {
    far: Far,
    at: u64,
    to: u64,
    now: Option<Box<dyn Read + Send + Sync>>,
    tries: u32,
}

impl Stream {
    pub fn left(&self) -> u64 {
        self.to - self.at
    }
}

impl Read for Stream {
    fn read(&mut self, b: &mut [u8]) -> std::io::Result<usize> {
        let most = (self.to - self.at).min(b.len() as u64) as usize;
        if most == 0 {
            return Ok(0);
        }
        loop {
            let got = match &mut self.now {
                Some(r) => r.read(&mut b[..most]).map_err(|e| e.to_string()),
                None => match self.far.connect(self.at, self.to) {
                    Ok(r) => {
                        self.now = Some(r);
                        continue;
                    }
                    Err(e) => Err(e.to_string()),
                },
            };
            match got {
                Ok(n) if n > 0 => {
                    self.at += n as u64;
                    self.tries = 0;
                    return Ok(n);
                }
                other => {
                    // It ended before its end, or failed.
                    let why = other.err().unwrap_or_else(|| "ended too early".into());
                    self.now = None;
                    self.tries += 1;
                    if self.tries >= TRIES {
                        return Err(std::io::Error::other(format!("{}: {why}", self.far.name)));
                    }
                    eprintln!("{} at {}: {why}, once more", self.far.name, self.at);
                    std::thread::sleep(Duration::from_millis(first_wait() << self.tries.min(5)));
                }
            }
        }
    }
}
