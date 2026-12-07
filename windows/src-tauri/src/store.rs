//! The files thrown into the bag, as on the Mac (BagStore.swift): they're
//! moved into a folder of their own and can be put back where they came from.

use serde::{Deserialize, Serialize};
use std::fs;
use std::io;
use std::path::{Path, PathBuf};
use std::time::{SystemTime, UNIX_EPOCH};

#[derive(Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct BagItem {
    pub id: String,
    pub name: String,
    pub stored_name: String,
    pub original_path: String,
    pub added_at: f64,
}

pub struct BagStore {
    pub folder: PathBuf,
    manifest: PathBuf,
    /// Where things go back to when their old folder is gone.
    fallback: PathBuf,
    pub items: Vec<BagItem>,
}

impl BagStore {
    /// `support` is the app's own data folder; the bag lives in `support/Bag`.
    pub fn new(support: PathBuf, fallback: PathBuf) -> Self {
        let folder = support.join("Bag");
        let _ = fs::create_dir_all(&folder);
        let mut store = BagStore { manifest: support.join("manifest.json"), folder, fallback, items: vec![] };
        store.load();
        store.reconcile();
        store
    }

    pub fn path_of(&self, item: &BagItem) -> PathBuf {
        self.folder.join(&item.stored_name)
    }

    /// Moves files into the bag. Returns how many went in and what failed.
    pub fn add(&mut self, paths: &[PathBuf]) -> (usize, Vec<String>) {
        let mut added = 0;
        let mut errors = vec![];
        let bag = canonical(&self.folder);
        for source in paths {
            let name = match source.file_name() {
                Some(n) if source.is_absolute() => n.to_string_lossy().into_owned(),
                _ => continue,
            };
            // Ignore things already in the bag, the bag itself, or a folder holding it.
            let real = canonical(source);
            if real.starts_with(&bag) || bag.starts_with(&real) {
                continue;
            }
            let dest = unique(&self.folder, &name);
            match move_item(source, &dest) {
                Ok(()) => {
                    self.items.push(BagItem {
                        id: uuid::Uuid::new_v4().to_string(),
                        name: name.clone(),
                        stored_name: dest.file_name().unwrap().to_string_lossy().into_owned(),
                        original_path: source.to_string_lossy().into_owned(),
                        added_at: now(),
                    });
                    added += 1;
                }
                Err(e) => errors.push(format!("{name}: {e}")),
            }
        }
        self.save();
        (added, errors)
    }

    /// Puts one item back where it came from (or on the desktop if that
    /// folder is gone).
    pub fn take_out(&mut self, id: &str) -> io::Result<()> {
        let Some(item) = self.items.iter().find(|i| i.id == id).cloned() else { return Ok(()) };
        let stored = self.path_of(&item);
        let original = PathBuf::from(&item.original_path);
        let mut parent = original.parent().map(Path::to_path_buf).unwrap_or_else(|| self.fallback.clone());
        if !parent.is_dir() {
            parent = self.fallback.clone();
        }
        let name = original.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or(item.name.clone());
        let dest = unique(&parent, &name);
        if fs::symlink_metadata(&stored).is_ok() {
            move_item(&stored, &dest)?;
        }
        self.items.retain(|i| i.id != item.id);
        self.save();
        Ok(())
    }

    pub fn take_out_all(&mut self) -> Vec<String> {
        let ids: Vec<(String, String)> = self.items.iter().map(|i| (i.id.clone(), i.name.clone())).collect();
        ids.into_iter()
            .filter_map(|(id, name)| self.take_out(&id).err().map(|e| format!("{name}: {e}")))
            .collect()
    }

    // Persistence

    fn load(&mut self) {
        let Ok(data) = fs::read(&self.manifest) else { return };
        let Ok(items) = serde_json::from_slice::<Vec<BagItem>>(&data) else { return };
        // Only plain names inside the bag folder and absolute original paths.
        self.items = items.into_iter().filter(|i| plain_name(&i.stored_name) && Path::new(&i.original_path).is_absolute()).collect();
    }

    fn save(&self) {
        if let Ok(data) = serde_json::to_vec_pretty(&self.items) {
            // Written beside, then swapped in, so a crash can't leave half a manifest.
            let tmp = self.manifest.with_extension("json.tmp");
            if fs::write(&tmp, data).is_ok() {
                let _ = fs::rename(&tmp, &self.manifest);
            }
        }
    }

    /// Drops entries whose files are gone, and adopts files put into the
    /// bag folder by hand.
    fn reconcile(&mut self) {
        let folder = self.folder.clone();
        self.items.retain(|i| fs::symlink_metadata(folder.join(&i.stored_name)).is_ok());
        let known: Vec<String> = self.items.iter().map(|i| i.stored_name.clone()).collect();
        if let Ok(entries) = fs::read_dir(&self.folder) {
            for entry in entries.flatten() {
                let name = entry.file_name().to_string_lossy().into_owned();
                if name.starts_with('.') || known.contains(&name) || !plain_name(&name) {
                    continue;
                }
                self.items.push(BagItem {
                    id: uuid::Uuid::new_v4().to_string(),
                    original_path: self.fallback.join(&name).to_string_lossy().into_owned(),
                    stored_name: name.clone(),
                    name,
                    added_at: now(),
                });
            }
        }
        self.save();
    }
}

/// A single file name: no separators, drive letters, streams or dot names.
fn plain_name(name: &str) -> bool {
    !name.is_empty() && name != "." && name != ".." && !name.contains(['/', '\\', ':', '\0'])
}

fn now() -> f64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_secs_f64()).unwrap_or(0.0)
}

/// The real location (links resolved), or the path as given if it can't be resolved.
fn canonical(p: &Path) -> PathBuf {
    fs::canonicalize(p).unwrap_or_else(|_| p.to_path_buf())
}

/// `name`, or `name 2`, `name 3`… so nothing is ever overwritten.
fn unique(dir: &Path, name: &str) -> PathBuf {
    let mut candidate = dir.join(name);
    let path = Path::new(name);
    let base = path.file_stem().map(|s| s.to_string_lossy().into_owned()).unwrap_or_else(|| name.to_string());
    let ext = path.extension().map(|s| s.to_string_lossy().into_owned());
    let mut n = 2;
    while fs::symlink_metadata(&candidate).is_ok() {
        candidate = dir.join(match &ext {
            Some(e) => format!("{base} {n}.{e}"),
            None => format!("{base} {n}"),
        });
        n += 1;
    }
    candidate
}

/// Moves a file or folder. Across drives a rename isn't possible, so it's
/// copied then removed (links are refused rather than followed).
fn move_item(from: &Path, to: &Path) -> io::Result<()> {
    match fs::rename(from, to) {
        Ok(()) => Ok(()),
        Err(e) if is_cross_device(&e) => {
            copy_all(from, to).inspect_err(|_| {
                let _ = remove_all(to);
            })?;
            remove_all(from)
        }
        Err(e) => Err(e),
    }
}

fn is_cross_device(e: &io::Error) -> bool {
    // ERROR_NOT_SAME_DEVICE on Windows, EXDEV elsewhere.
    let code = if cfg!(windows) { 17 } else { 18 };
    e.raw_os_error() == Some(code) || e.kind() == io::ErrorKind::CrossesDevices
}

fn copy_all(from: &Path, to: &Path) -> io::Result<()> {
    let meta = fs::symlink_metadata(from)?;
    if meta.file_type().is_symlink() {
        return Err(io::Error::new(io::ErrorKind::Unsupported, "links can't be moved to another drive"));
    }
    if meta.is_dir() {
        fs::create_dir(to)?;
        for entry in fs::read_dir(from)? {
            let entry = entry?;
            copy_all(&entry.path(), &to.join(entry.file_name()))?;
        }
        Ok(())
    } else {
        fs::copy(from, to).map(|_| ())
    }
}

fn remove_all(p: &Path) -> io::Result<()> {
    let meta = fs::symlink_metadata(p)?;
    if meta.is_dir() && !meta.file_type().is_symlink() {
        fs::remove_dir_all(p)
    } else {
        fs::remove_file(p)
    }
}
