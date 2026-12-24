//! Where finished files go: into a release on GitHub, or into a folder.
use crate::source::{again, agent};
use crate::{fail, Result};
use std::collections::BTreeMap;
use std::io::Read;
use std::path::PathBuf;

pub enum To {
    Folder(PathBuf),
    Release(Release),
}

pub struct Release {
    api: String,
    uploads: String,
    repo: String,
    token: String,
    id: u64,
}

/// One file that is there.
#[derive(Clone, Debug, PartialEq)]
pub struct Asset {
    pub size: u64,
    pub url: String,
    id: u64,
    whole: bool,
}

impl To {
    /// `owner/repo@tag`, or a folder. The token is in `GITHUB_TOKEN`.
    pub fn open(to: &str) -> Result<Self> {
        let Some((repo, tag)) = to.split_once('@').filter(|t| t.0.contains('/')) else {
            std::fs::create_dir_all(to)?;
            return Ok(To::Folder(to.into()));
        };
        let env = |k: &str, other: &str| std::env::var(k).ok().filter(|v| !v.is_empty()).unwrap_or(other.into());
        let mut r = Release {
            api: env("GITHUB_API_URL", "https://api.github.com"),
            uploads: env("GITHUB_UPLOADS_URL", "https://uploads.github.com"),
            repo: repo.into(),
            token: env("GITHUB_TOKEN", ""),
            id: 0,
        };
        let v = r.get(&format!("releases/tags/{tag}"))?;
        r.id = v["id"]
            .as_u64()
            .ok_or_else(|| fail(format!("there is no release {tag}")))?;
        Ok(To::Release(r))
    }

    /// Every file that is there and whole, by its name.
    pub fn list(&self) -> Result<BTreeMap<String, Asset>> {
        Ok(self.all()?.into_iter().filter(|a| a.1.whole).collect())
    }

    fn all(&self) -> Result<BTreeMap<String, Asset>> {
        let mut out = BTreeMap::new();
        match self {
            To::Folder(f) => {
                for e in std::fs::read_dir(f)? {
                    let e = e?;
                    let name = e.file_name().to_string_lossy().into_owned();
                    let a = Asset {
                        size: e.metadata()?.len(),
                        url: e.path().to_string_lossy().into_owned(),
                        id: 0,
                        whole: !name.ends_with(".unfinished"),
                    };
                    out.insert(name, a);
                }
            }
            To::Release(r) => {
                for page in 1.. {
                    let v = r.get(&format!("releases/{}/assets?per_page=100&page={page}", r.id))?;
                    let l = v.as_array().cloned().unwrap_or_default();
                    for a in &l {
                        let text = |k: &str| a[k].as_str().unwrap_or("").to_owned();
                        let asset = Asset {
                            size: a["size"].as_u64().unwrap_or(0),
                            url: text("browser_download_url"),
                            id: a["id"].as_u64().unwrap_or(0),
                            whole: text("state") == "uploaded",
                        };
                        out.insert(text("name"), asset);
                    }
                    if l.len() < 100 {
                        break;
                    }
                }
            }
        }
        Ok(out)
    }

    pub fn has(&self, name: &str, size: u64) -> Result<bool> {
        Ok(self.list()?.get(name).is_some_and(|a| a.size == size))
    }

    pub fn remove(&self, name: &str) -> Result<()> {
        let Some(a) = self.all()?.remove(name) else {
            return Ok(());
        };
        match self {
            To::Folder(f) => std::fs::remove_file(f.join(name))?,
            To::Release(r) => r.delete(a.id)?,
        }
        Ok(())
    }

    /// Puts a file there from a stream, without keeping it anywhere on the way. `make` is asked for the stream again when a
    /// try fails. A half file from before is replaced.
    pub fn put(
        &self,
        name: &str,
        size: u64,
        make: &mut dyn FnMut() -> Result<Box<dyn Read + Send + Sync>>,
    ) -> Result<()> {
        again(name, &mut || {
            let from = make()?;
            match self {
                To::Folder(f) => {
                    let part = f.join(format!("{name}.unfinished"));
                    let n = std::io::copy(&mut from.take(size + 1), &mut std::fs::File::create(&part)?)?;
                    if n != size {
                        return Err(fail(format!("{n} bytes and not {size}")));
                    }
                    std::fs::rename(part, f.join(name))?;
                }
                To::Release(r) => {
                    self.remove(name)?;
                    r.upload(name, size, from)?;
                }
            }
            Ok(())
        })
    }

    pub fn put_bytes(&self, name: &str, b: Vec<u8>) -> Result<()> {
        self.put(name, b.len() as u64, &mut || {
            Ok(Box::new(std::io::Cursor::new(b.clone())))
        })
    }

    pub fn put_file(&self, name: &str, path: &std::path::Path) -> Result<()> {
        let size = std::fs::metadata(path)?.len();
        self.put(name, size, &mut || Ok(Box::new(std::fs::File::open(path)?)))
    }

    /// A small file back as it is there.
    pub fn read(&self, name: &str) -> Result<Option<Vec<u8>>> {
        let Some(a) = self.list()?.remove(name) else {
            return Ok(None);
        };
        match self {
            To::Folder(f) => Ok(Some(std::fs::read(f.join(name))?)),
            To::Release(r) => again(name, &mut || {
                let mut q = agent()
                    .get(format!("{}/repos/{}/releases/assets/{}", r.api, r.repo, a.id))
                    .header("accept", "application/octet-stream");
                q = r.sign(q);
                let mut a = q.call()?;
                if a.status() != 200 {
                    return Err(fail(format!("status {}", a.status())));
                }
                Ok(Some(a.body_mut().with_config().limit(1 << 30).read_to_vec()?))
            }),
        }
    }
}

impl Release {
    fn sign<B>(&self, q: ureq::RequestBuilder<B>) -> ureq::RequestBuilder<B> {
        let q = q.header("x-github-api-version", "2022-11-28");
        if self.token.is_empty() {
            q
        } else {
            q.header("authorization", format!("Bearer {}", self.token))
        }
    }

    fn get(&self, path: &str) -> Result<serde_json::Value> {
        again(path, &mut || {
            let q = agent()
                .get(format!("{}/repos/{}/{path}", self.api, self.repo))
                .header("accept", "application/vnd.github+json");
            let mut a = self.sign(q).call()?;
            if a.status() != 200 {
                return Err(fail(format!("status {}", a.status())));
            }
            Ok(serde_json::from_str(&a.body_mut().read_to_string()?)?)
        })
    }

    fn delete(&self, id: u64) -> Result<()> {
        let q = agent().delete(format!("{}/repos/{}/releases/assets/{id}", self.api, self.repo));
        let a = self.sign(q).call()?;
        match a.status().as_u16() {
            204 | 404 => Ok(()),
            s => Err(fail(format!("status {s} when deleting"))),
        }
    }

    fn upload(&self, name: &str, size: u64, from: Box<dyn Read + Send + Sync>) -> Result<()> {
        let q = agent()
            .post(format!(
                "{}/repos/{}/releases/{}/assets?name={name}",
                self.uploads, self.repo, self.id
            ))
            .header("content-type", "application/octet-stream")
            .header("content-length", size.to_string());
        let mut from = from.take(size);
        let mut a = self.sign(q).send(ureq::SendBody::from_reader(&mut from))?;
        let status = a.status();
        let text = a.body_mut().read_to_string().unwrap_or_default();
        if status != 201 {
            return Err(fail(format!(
                "status {status} when uploading: {}",
                text.chars().take(300).collect::<String>()
            )));
        }
        let v: serde_json::Value = serde_json::from_str(&text)?;
        if v["size"].as_u64() != Some(size) {
            return Err(fail("the uploaded file has another size"));
        }
        Ok(())
    }
}
