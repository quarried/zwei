use serde_json::{json, Value as JV};
use std::io::{Read, Seek, SeekFrom};
use std::os::unix::fs::{DirBuilderExt, MetadataExt, OpenOptionsExt, PermissionsExt};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};
use zwei_core::ipc::running;
use zwei_core::paths::Paths;

pub const BUNDLE_ID: &str = "net.computatorium.zwei";
const DEFAULT_REPO: Option<&str> = option_env!("ZWEI_REPO");
const HELPER: &str = "Contents/Helpers/zwei";
const OFFICIAL_REPO: &str = "quarried/zwei";
const ARCHIVE_LIMIT: u64 = 256 * 1024 * 1024;
const ARCHIVE_CACHE: &str = "Library/Caches/Zwei/downloads";

pub struct Release {
    pub version: String,
    pub notes: String,
    asset: ReleaseAsset,
}

enum ReleaseAsset {
    Archive { url: String, sha256: String },
    Source(String),
    Missing(String),
}

impl Release {
    pub fn source_url(&self) -> Option<&str> {
        match &self.asset {
            ReleaseAsset::Source(url) => Some(url),
            _ => None,
        }
    }

    pub fn unavailable(&self) -> Option<&str> {
        match &self.asset {
            ReleaseAsset::Missing(why) => Some(why),
            _ => None,
        }
    }

    pub fn source_update_blocker(&self) -> Option<String> {
        self.source_url()?;
        let app = managed_app()?;
        source_install_allowed(&app, true).err()
    }
}

fn source_page<'a>(value: &'a JV, version: &str) -> Option<&'a str> {
    let page = nonblank(value.as_str())?;
    let (repo, tag) = page
        .strip_prefix("https://github.com/")?
        .split_once("/releases/tag/")?;
    let (owner, name) = repo.split_once('/')?;
    let repo_part = |part: &str| {
        !part.is_empty()
            && !part.starts_with('.')
            && part
                .bytes()
                .all(|c| c.is_ascii_alphanumeric() || b"-_.".contains(&c))
    };
    (repo_part(owner) && repo_part(name) && release_version(tag) == version && valid_tag(tag))
        .then_some(page)
}

#[derive(Eq, Ord, PartialEq, PartialOrd)]
enum Identifier<'a> {
    Number(usize, &'a str),
    Text(&'a str),
}

#[derive(Eq, Ord, PartialEq, PartialOrd)]
struct Version<'a> {
    core: Vec<Identifier<'a>>,
    stable: bool,
    pre: Vec<Identifier<'a>>,
}

fn version_key(value: &str) -> Option<Version<'_>> {
    fn parts(s: &str, build: bool) -> Option<Vec<Identifier<'_>>> {
        s.split('.')
            .map(|part| {
                if part.is_empty() || !part.bytes().all(|c| c.is_ascii_alphanumeric() || c == b'-')
                {
                    None
                } else if !build && part.bytes().all(|c| c.is_ascii_digit()) {
                    (part == "0" || !part.starts_with('0'))
                        .then_some(Identifier::Number(part.len(), part))
                } else {
                    Some(Identifier::Text(part))
                }
            })
            .collect()
    }
    let value = if let Some((v, build)) = value.split_once('+') {
        parts(build, true)?;
        v
    } else {
        value
    };
    let (core, pre) = if let Some((v, p)) = value.split_once('-') {
        (v, parts(p, false)?)
    } else {
        (value, Vec::new())
    };
    let core = parts(core, false)?;
    if core.len() != 3 || core.iter().any(|id| matches!(id, Identifier::Text(_))) {
        return None;
    }
    Some(Version {
        core,
        stable: pre.is_empty(),
        pre,
    })
}

fn valid_tag(tag: &str) -> bool {
    tag.strip_prefix('v').and_then(version_key).is_some()
}

pub fn newer(a: &str, b: &str) -> bool {
    version_key(a)
        .zip(version_key(b))
        .is_some_and(|(a, b)| a > b)
}

fn sh(cmd: &str, args: &[&str]) -> Result<String, String> {
    let out = Command::new(cmd)
        .args(args)
        .output()
        .map_err(|e| format!("{cmd}: {e}"))?;
    if out.status.success() {
        Ok(String::from_utf8_lossy(&out.stdout).trim().to_string())
    } else {
        let error = String::from_utf8_lossy(&out.stderr);
        Err(nonblank(Some(&error))
            .map(str::to_owned)
            .unwrap_or_else(|| format!("{cmd}: {}", out.status)))
    }
}

fn curl(url: &str, args: &[&str]) -> Result<String, String> {
    if !url.starts_with("https://") {
        return Err("Update URLs must use HTTPS.".into());
    }
    let mut all = vec![
        "-q",
        "-fsSL",
        "--proto",
        "=https",
        "--proto-redir",
        "=https",
        "--connect-timeout",
        "15",
        "--speed-limit",
        "1024",
        "--speed-time",
        "60",
    ];
    all.extend(args);
    all.extend(["--globoff", "--", url]);
    sh("/usr/bin/curl", &all)
}

fn fetch(url: &str) -> Result<String, String> {
    curl(
        url,
        &[
            "-H",
            "Accept: application/json",
            "--max-time",
            "20",
            "--max-filesize",
            "2097152",
        ],
    )
    .map_err(|e| format!("could not reach {url}: {e}"))
}

fn nonblank(value: Option<&str>) -> Option<&str> {
    value.map(str::trim).filter(|s| !s.is_empty())
}

fn default_manifest_url(repo: Option<&str>) -> String {
    let repo = nonblank(repo).unwrap_or(OFFICIAL_REPO);
    format!("https://api.github.com/repos/{repo}/releases/latest")
}

pub fn manifest_url(paths: &Paths) -> String {
    let env = std::env::var("ZWEI_UPDATE_URL").ok();
    if let Some(url) = nonblank(env.as_deref()) {
        return url.to_string();
    }
    let file = paths.data.join("update-url");
    let settings = file
        .symlink_metadata()
        .ok()
        .filter(|m| m.is_file() && m.len() <= 8192)
        .and_then(|_| std::fs::read_to_string(file).ok());
    if let Some(url) = nonblank(settings.as_deref()) {
        return url.to_string();
    }
    default_manifest_url(DEFAULT_REPO)
}

fn arch() -> &'static str {
    if cfg!(target_arch = "aarch64") {
        "arm64"
    } else {
        "x86_64"
    }
}

fn release_version(value: &str) -> &str {
    value.strip_prefix('v').unwrap_or(value)
}

pub fn latest(paths: &Paths) -> Result<Release, String> {
    let url = manifest_url(paths);
    let body: JV = serde_json::from_str(&fetch(&url)?).map_err(|e| format!("bad manifest: {e}"))?;
    manifest_release(&url, &body, fetch)
}

fn manifest_release(
    url: &str,
    body: &JV,
    checksum: impl Fn(&str) -> Result<String, String>,
) -> Result<Release, String> {
    let archive_missing = |version| {
        format!(
            "Zwei {version} has no archive for {} Macs yet; try again later",
            arch()
        )
    };
    let checksum_missing = |version| {
        format!(
            "Zwei {version} has no SHA-256 checksum for {} yet; try again later",
            arch()
        )
    };
    if body["draft"] == true {
        return Err("The release is still a draft.".into());
    }
    if let Some(v) = body.get("version").and_then(JV::as_str) {
        let version = release_version(v);
        version_key(version).ok_or("Invalid release version.")?;
        let asset = if !body["source"].is_null()
            && body.get("assets").is_none()
            && body.get("url").is_none()
        {
            let page = source_page(&body["source"], version).ok_or("Invalid release source.")?;
            ReleaseAsset::Source(page.into())
        } else {
            let pick = match body.get("assets") {
                Some(assets) => assets.get(arch()),
                None => Some(body),
            };
            match pick.map(|p| (nonblank(p["url"].as_str()), nonblank(p["sha256"].as_str()))) {
                None => source_page(&body["source"], version).map_or_else(
                    || ReleaseAsset::Missing(archive_missing(version)),
                    |p| ReleaseAsset::Source(p.into()),
                ),
                Some((None, _)) => ReleaseAsset::Missing(archive_missing(version)),
                Some((_, None)) => ReleaseAsset::Missing(checksum_missing(version)),
                Some((Some(asset), Some(sha))) => {
                    let url = if asset.contains("://") {
                        asset.to_string()
                    } else {
                        let base = url
                            .rsplit_once('/')
                            .map(|(base, _)| base)
                            .unwrap_or_default();
                        format!("{base}/{}", asset.trim_start_matches('/'))
                    };
                    archive(&url, sha, None)?
                }
            }
        };
        return Ok(Release {
            version: version.to_string(),
            notes: body["notes"].as_str().unwrap_or("").to_string(),
            asset,
        });
    }

    let tag = body["tag_name"].as_str().ok_or("manifest has no version")?;
    if !valid_tag(tag) {
        return Err("Invalid release tag.".into());
    }
    let version = release_version(tag);
    let name = format!("Zwei-{version}-macos-{}.tar.gz", arch());
    let assets = body["assets"].as_array().ok_or("Missing release assets.")?;
    let find = |name: &str| -> Result<Option<&str>, String> {
        let mut matches = assets.iter().filter(|a| a["name"] == name);
        let Some(asset) = matches.next() else {
            return Ok(None);
        };
        if matches.next().is_some() {
            return Err(format!("Duplicate release asset {name}."));
        }
        let link = nonblank(asset["browser_download_url"].as_str())
            .filter(|s| s.starts_with("https://"))
            .ok_or_else(|| format!("Invalid URL for {name}."))?;
        Ok(Some(link))
    };
    let asset = match (find(&name)?, find(&format!("{name}.sha256"))?) {
        (Some(link), Some(sha_url)) => archive(link, &checksum(sha_url)?, Some(&name))?,
        (Some(_), None) => ReleaseAsset::Missing(checksum_missing(version)),
        (None, Some(_)) => ReleaseAsset::Missing(archive_missing(version)),
        (None, None) => source_page(&body["html_url"], version).map_or_else(
            || ReleaseAsset::Missing(archive_missing(version)),
            |p| ReleaseAsset::Source(p.into()),
        ),
    };
    Ok(Release {
        version: version.to_string(),
        notes: body["body"].as_str().unwrap_or("").to_string(),
        asset,
    })
}

fn archive(url: &str, checksum: &str, name: Option<&str>) -> Result<ReleaseAsset, String> {
    if !url.starts_with("https://") {
        return Err("Release archives must use HTTPS.".into());
    }
    let mut fields = checksum.split_whitespace();
    let sha = fields.next().unwrap_or_default();
    if sha.len() != 64
        || !sha.bytes().all(|b| b.is_ascii_hexdigit())
        || fields
            .next()
            .is_some_and(|file| Some(file.strip_prefix('*').unwrap_or(file)) != name)
        || fields.next().is_some()
    {
        return Err("Invalid SHA-256 checksum for this release archive.".into());
    }
    Ok(ReleaseAsset::Archive {
        url: url.into(),
        sha256: sha.into(),
    })
}

fn home() -> Option<PathBuf> {
    std::env::var_os("HOME")
        .map(PathBuf::from)
        .filter(|p| p.is_absolute())
}

fn plist_value(app: &Path, key: &str) -> Result<String, String> {
    let plist = app.join("Contents/Info.plist");
    sh(
        "/usr/bin/plutil",
        &["-extract", key, "raw", "-o", "-", &plist.to_string_lossy()],
    )
}

fn bundle_id(app: &Path) -> Option<String> {
    if !app.symlink_metadata().is_ok_and(|m| m.is_dir())
        || !app.join("Contents/MacOS/Zwei").is_file()
    {
        return None;
    }
    plist_value(app, "CFBundleIdentifier")
        .ok()
        .filter(|s| s == BUNDLE_ID)
}

fn helper_bundle(helper: &Path) -> Option<&Path> {
    let app = helper.ancestors().nth(3)?;
    (app.extension()
        .is_some_and(|s| s.eq_ignore_ascii_case("app"))
        && helper.strip_prefix(app).ok()? == Path::new(HELPER))
    .then_some(app)
}

fn default_apps(home: Option<&Path>) -> Vec<PathBuf> {
    let mut paths = vec![PathBuf::from("/Applications/Zwei.app")];
    paths.extend(home.map(|p| p.join("Applications/Zwei.app")));
    paths
}

fn managed_app() -> Option<PathBuf> {
    if let Some(exe) = std::env::current_exe()
        .ok()
        .and_then(|p| p.canonicalize().ok())
    {
        if let Some(app) = helper_bundle(&exe).filter(|app| bundle_id(app).is_some()) {
            return Some(app.to_path_buf());
        }
    }
    default_apps(home().as_deref())
        .into_iter()
        .find(|p| bundle_id(p).is_some())
}

pub fn app_path() -> Option<PathBuf> {
    managed_app().or_else(|| {
        let found = sh(
            "mdfind",
            &[&format!("kMDItemCFBundleIdentifier == '{BUNDLE_ID}'")],
        )
        .ok()?;
        found
            .lines()
            .map(PathBuf::from)
            .find(|p| p.is_absolute() && bundle_id(p).is_some())
    })
}

pub fn via_brew() -> bool {
    ["/opt/homebrew/Caskroom/zwei", "/usr/local/Caskroom/zwei"]
        .iter()
        .any(|p| Path::new(p).is_dir())
}

fn cli_locations(home: Option<&Path>, create: bool) -> Vec<PathBuf> {
    let mut paths = Vec::new();
    if let Some(mut dir) = home
        .and_then(|p| p.canonicalize().ok())
        .filter(|p| p.is_dir())
    {
        for part in [".local", "bin"] {
            dir.push(part);
            if create
                && dir
                    .symlink_metadata()
                    .is_err_and(|e| e.kind() == std::io::ErrorKind::NotFound)
            {
                let _ = std::fs::create_dir(&dir);
            }
            if !dir.symlink_metadata().is_ok_and(|m| m.is_dir()) {
                break;
            }
            if part == "bin" {
                paths.push(dir.join("zwei"));
            }
        }
    }
    let system = Path::new("/usr/local/bin");
    if system.canonicalize().is_ok_and(|p| p == system) {
        paths.push(system.join("zwei"));
    }
    paths
}

fn known_helper(path: &Path) -> bool {
    (executable_on(path, "arm64") || executable_on(path, "x86_64"))
        && verify_code(path, &format!("identifier \"{BUNDLE_ID}\""), false).is_ok()
}

fn resolved_dangling(path: &Path) -> Option<PathBuf> {
    for parent in path.ancestors().skip(1) {
        if let Ok(real) = parent.canonicalize() {
            let suffix = path.strip_prefix(parent).ok()?;
            if suffix
                .components()
                .all(|c| matches!(c, std::path::Component::Normal(_)))
            {
                return Some(real.join(suffix));
            }
            return None;
        }
    }
    None
}

fn owned_cli(path: &Path, meta: &std::fs::Metadata, admitted: &[PathBuf]) -> bool {
    if meta.is_file() {
        return std::env::current_exe()
            .and_then(|exe| exe.canonicalize())
            .ok()
            .zip(path.canonicalize().ok())
            .is_some_and(|(exe, link)| exe == link && known_helper(path));
    }
    if !meta.file_type().is_symlink() {
        return false;
    }
    let Ok(link) = std::fs::read_link(path) else {
        return false;
    };
    let target = path.parent().unwrap_or(Path::new("")).join(link);
    match target.canonicalize() {
        Ok(real) => helper_bundle(&real).is_some_and(|app| {
            admitted
                .iter()
                .any(|path| path.canonicalize().ok().as_deref() == Some(app))
                && bundle_id(app).is_some()
                && known_helper(&real)
        }),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => resolved_dangling(&target)
            .is_some_and(|target| {
                admitted
                    .iter()
                    .filter_map(|app| resolved_dangling(app))
                    .any(|app| target == app.join(HELPER))
            }),
        Err(_) => false,
    }
}

fn admitted_apps(home: Option<&Path>, app: Option<&Path>) -> Vec<PathBuf> {
    default_apps(home)
        .into_iter()
        .chain(app.map(Path::to_path_buf))
        .collect()
}

fn unchanged(path: &Path, previous: &std::fs::Metadata) -> bool {
    path.symlink_metadata()
        .is_ok_and(|m| m.dev() == previous.dev() && m.ino() == previous.ino())
}

fn link_cli_at(path: &Path, helper: &Path, admitted: &[PathBuf], create: bool) -> bool {
    let meta = match path.symlink_metadata() {
        Ok(meta) if owned_cli(path, &meta, admitted) => meta,
        Err(e) if create && e.kind() == std::io::ErrorKind::NotFound => {
            return std::os::unix::fs::symlink(helper, path).is_ok();
        }
        _ => return false,
    };
    if std::fs::read_link(path).is_ok_and(|p| p == helper) {
        return true;
    }
    let Some(parent) = path.parent() else {
        return false;
    };
    let Ok(stage) = Stage::in_dir(parent) else {
        return false;
    };
    let staged_link = stage.0.join("zwei");
    std::os::unix::fs::symlink(helper, &staged_link).is_ok()
        && unchanged(path, &meta)
        && std::fs::rename(staged_link, path).is_ok()
}

fn completion_paths(home: &Path) -> Vec<(&'static str, PathBuf)> {
    let first = |dirs: Vec<PathBuf>| dirs.into_iter().find(|d| d.is_dir());
    let mut out = Vec::new();
    if home.join(".config/fish").is_dir() {
        out.push(("fish", home.join(".config/fish/completions/zwei.fish")));
    }
    let site = [
        "/opt/homebrew/share/zsh/site-functions",
        "/usr/local/share/zsh/site-functions",
    ];
    if let Some(d) = first(site.map(PathBuf::from).to_vec()) {
        out.push(("zsh", d.join("_zwei")));
    }
    if let Some(d) = first(vec![
        home.join(".local/share/bash-completion/completions"),
        "/opt/homebrew/etc/bash_completion.d".into(),
        "/usr/local/etc/bash_completion.d".into(),
    ]) {
        out.push(("bash", d.join("zwei")));
    }
    if let Some(d) = first(vec![
        home.join("Library/Application Support/nushell"),
        home.join(".config/nushell"),
    ]) {
        out.push(("nu", d.join("autoload/zwei.nu")));
    }
    out
}

fn completions(home: &Path, local_only: bool, install: bool, removed: &mut Vec<String>) {
    let Ok(home) = home.canonicalize() else {
        return;
    };
    for (shell, path) in completion_paths(&home) {
        let Some(parent) = path.parent() else {
            continue;
        };
        if local_only && !path.starts_with(&home) {
            continue;
        }
        if install
            && !parent.exists()
            && parent
                .parent()
                .is_some_and(|p| p.canonicalize().is_ok_and(|d| d == p))
        {
            let _ = std::fs::create_dir(parent);
        }
        if !parent.canonicalize().is_ok_and(|d| d == parent) {
            continue;
        }
        let Some(text) = crate::completion(shell) else {
            continue;
        };
        if install {
            if let Ok(stage) = Stage::in_dir(parent) {
                let file = stage.0.join("completion");
                if std::fs::write(&file, text).is_ok() {
                    let _ = rename_bundle(&file, &path, libc::RENAME_EXCL);
                }
            }
        } else if path
            .symlink_metadata()
            .is_ok_and(|m| m.is_file() && m.len() == text.len() as u64)
            && std::fs::read_to_string(&path).is_ok_and(|s| s == text)
            && std::fs::remove_file(&path).is_ok()
        {
            removed.push(path.to_string_lossy().into_owned());
        }
    }
}

fn link_cli(app: &Path, local_only: bool) -> PathBuf {
    let home = home();
    if let Some(h) = &home {
        completions(h, local_only, true, &mut Vec::new());
    }
    let admitted = if local_only {
        vec![app.to_path_buf()]
    } else {
        admitted_apps(home.as_deref(), Some(app))
    };
    let helper = app.join(HELPER);
    let locations = cli_locations(home.as_deref(), true);
    let local = home
        .as_ref()
        .and_then(|p| p.canonicalize().ok())
        .map(|p| p.join(".local/bin/zwei"));
    let mut cli = None;
    for path in locations {
        let user = local.as_ref() == Some(&path);
        if (!local_only || user) && link_cli_at(&path, &helper, &admitted, user) && cli.is_none() {
            cli = Some(path);
        }
    }
    cli.unwrap_or(helper)
}

fn stopped(paths: &Paths) -> Result<std::fs::File, String> {
    use zwei_core::ipc::{self, ServeError};
    if paths
        .data
        .join("zwei.lock")
        .symlink_metadata()
        .is_ok_and(|m| !m.is_file())
    {
        return Err("Move the invalid zwei.lock aside before retrying.".into());
    }
    if running(paths) {
        let _ = ipc::request(
            paths,
            "eval",
            json!({ "code": "_zwei_native.host('app.terminate', {})" }),
            Some(Duration::from_secs(3)),
        );
    }
    let end = Instant::now() + Duration::from_secs(8);
    loop {
        match ipc::lock(paths) {
            Ok(lock) => return Ok(lock),
            Err(ServeError::Io(e)) => return Err(format!("Cannot lock Zwei: {e}")),
            Err(ServeError::Running) if Instant::now() < end => {
                std::thread::sleep(Duration::from_millis(100))
            }
            Err(ServeError::Running) => {
                return Err("Zwei is still running. Save open documents and quit the app.".into())
            }
        }
    }
}

pub fn quit(paths: &Paths) -> Result<(), String> {
    stopped(paths).map(drop)
}

fn serving(status: &JV, executable: &Path, version: &str) -> bool {
    use std::os::unix::ffi::OsStrExt;
    if status["version"] != version || status["headless"] != false {
        return false;
    }
    let Some(pid) = status["pid"]
        .as_i64()
        .and_then(|p| i32::try_from(p).ok())
        .filter(|p| *p > 0)
    else {
        return false;
    };
    let mut path = [0u8; 4096];
    let n = unsafe { libc::proc_pidpath(pid, path.as_mut_ptr().cast(), path.len() as u32) };
    let len = path.iter().position(|b| *b == 0).unwrap_or(path.len());
    n > 0
        && Path::new(std::ffi::OsStr::from_bytes(&path[..len]))
            .metadata()
            .is_ok_and(|m| unchanged(executable, &m))
}

fn profile_override() -> bool {
    [
        "ZWEI_CONFIG_DIR",
        "ZWEI_DATA_DIR",
        "XDG_CONFIG_HOME",
        "XDG_DATA_HOME",
    ]
    .iter()
    .any(|k| std::env::var_os(k).is_some_and(|v| !v.is_empty()))
}

fn open_bundle(
    app: &Path,
    profile: Option<&Paths>,
    open: impl FnOnce(&[&str]) -> Result<String, String>,
) -> Result<(), String> {
    let app = app.to_string_lossy();
    if let Some(paths) = profile {
        let config = std::path::absolute(&paths.config).map_err(|e| e.to_string())?;
        let data = std::path::absolute(&paths.data).map_err(|e| e.to_string())?;
        open(&[
            "-n",
            "--env",
            &format!("ZWEI_CONFIG_DIR={}", config.display()),
            "--env",
            &format!("ZWEI_DATA_DIR={}", data.display()),
            &app,
        ])?;
    } else {
        open(&[&app])?;
    }
    Ok(())
}

pub fn launch(paths: &Paths, app: &Path) -> Result<(), String> {
    let version = plist_value(app, "CFBundleShortVersionString")?;
    open_bundle(app, profile_override().then_some(paths), |args| {
        sh("/usr/bin/open", args)
    })
    .map_err(|e| {
        format!(
            "Could not open {}. Try opening it in Finder. {e}",
            app.display()
        )
    })?;
    let end = Instant::now() + Duration::from_secs(20);
    while Instant::now() < end {
        if let Ok(Some(status)) =
            zwei_core::ipc::request(paths, "status", JV::Null, Some(Duration::from_secs(1)))
        {
            if serving(&status, &app.join("Contents/MacOS/Zwei"), &version) {
                return Ok(());
            }
            return Err(format!(
                "A different copy of Zwei is running. Quit it, then open {}.",
                app.display()
            ));
        }
        std::thread::sleep(Duration::from_millis(150));
    }
    Err(format!(
        "Zwei {version} did not respond. Open {} in Finder and check {}.",
        app.display(),
        paths.log.display()
    ))
}

fn verify(file: &Path, want: &str) -> Result<(), String> {
    if want.is_empty() {
        return Err("release has no checksum; refusing to install".into());
    }
    let got = sh("/usr/bin/shasum", &["-a", "256", &file.to_string_lossy()])?;
    let got = got.split_whitespace().next().unwrap_or("");
    if !got.eq_ignore_ascii_case(want) {
        return Err(format!("checksum mismatch: expected {want}, got {got}"));
    }
    Ok(())
}

fn rename_bundle(a: &Path, b: &Path, flags: libc::c_uint) -> std::io::Result<()> {
    use std::os::unix::ffi::OsStrExt;
    let a = std::ffi::CString::new(a.as_os_str().as_bytes())?;
    let b = std::ffi::CString::new(b.as_os_str().as_bytes())?;
    if unsafe { libc::renamex_np(a.as_ptr(), b.as_ptr(), flags) } == 0 {
        Ok(())
    } else {
        Err(std::io::Error::last_os_error())
    }
}

struct Stage(PathBuf, std::fs::Metadata);

impl Stage {
    fn in_dir(dir: &Path) -> Result<Self, String> {
        let template = dir.join(".zwei-install.XXXXXXXX");
        let path = PathBuf::from(sh("/usr/bin/mktemp", &["-d", &template.to_string_lossy()])?);
        let meta = path.symlink_metadata().map_err(|e| e.to_string())?;
        if !meta.is_dir() {
            return Err("Invalid installation stage.".into());
        }
        Ok(Self(path, meta))
    }

    fn keep(mut self) -> PathBuf {
        std::mem::take(&mut self.0)
    }
}

impl Drop for Stage {
    fn drop(&mut self) {
        if unchanged(&self.0, &self.1) {
            let _ = std::fs::remove_dir_all(&self.0);
        }
    }
}

fn swap(
    new: &Path,
    target: &Path,
    previous: Option<&std::fs::Metadata>,
    version: &str,
) -> Result<Stage, String> {
    let stage = Stage::in_dir(target.parent().ok_or("invalid installation directory")?)?;
    let staged = stage.0.join("Zwei.app");
    let origin = new.metadata().map_err(|e| e.to_string())?.dev();
    let destination = stage.0.metadata().map_err(|e| e.to_string())?.dev();
    if origin != destination {
        sh(
            "/usr/bin/ditto",
            &[&new.to_string_lossy(), &staged.to_string_lossy()],
        )?;
        verify_bundle(&staged, version)?;
    } else {
        std::fs::rename(new, &staged).map_err(|e| e.to_string())?;
    }
    let flags = match previous {
        Some(meta) if !unchanged(target, meta) => {
            return Err(format!(
                "{} changed during installation. Retry the update.",
                target.display()
            ))
        }
        Some(_) => libc::RENAME_SWAP,
        None => libc::RENAME_EXCL,
    };
    rename_bundle(&staged, target, flags).map_err(|e| {
        format!(
            "Could not install {} atomically ({e}). Check its permissions.",
            target.display()
        )
    })?;
    if previous.is_some_and(|m| !unchanged(&staged, m)) {
        return Err(format!(
            "{} changed during the swap. The displaced folder was kept in {}.",
            target.display(),
            stage.keep().display()
        ));
    }
    Ok(stage)
}

fn writable(dir: &Path) -> bool {
    Stage::in_dir(dir).is_ok()
}

fn can_write(path: &Path) -> bool {
    use std::os::unix::ffi::OsStrExt;
    std::ffi::CString::new(path.as_os_str().as_bytes())
        .is_ok_and(|p| unsafe { libc::access(p.as_ptr(), libc::W_OK) } == 0)
}

fn macho_executable(path: &Path, architecture: &str) -> std::io::Result<bool> {
    let (cpu, subtype) = if architecture == "arm64" {
        (0x0100_000c, 0)
    } else {
        (0x0100_0007, 3)
    };
    let mut file = std::fs::File::open(path)?;
    let len = file.metadata()?.len();
    let mut header = [0; 32];
    file.read_exact(&mut header)?;
    let le32 = |bytes: &[u8]| u32::from_le_bytes(bytes.try_into().unwrap());
    let be32 = |bytes: &[u8]| u32::from_be_bytes(bytes.try_into().unwrap());
    let be64 = |bytes: &[u8]| u64::from_be_bytes(bytes.try_into().unwrap());
    let compatible =
        |cpu_type: u32, cpu_subtype: u32| cpu_type == cpu && cpu_subtype & 0x00ff_ffff == subtype;
    let executable = |h: &[u8]| {
        h[..4] == [0xcf, 0xfa, 0xed, 0xfe]
            && compatible(le32(&h[4..8]), le32(&h[8..12]))
            && le32(&h[12..16]) == 2
    };
    let wide = match header[..4] {
        [0xca, 0xfe, 0xba, 0xbe] => false,
        [0xca, 0xfe, 0xba, 0xbf] => true,
        _ => return Ok(executable(&header)),
    };
    let count = u64::from(be32(&header[4..8]));
    let stride = if wide { 32 } else { 20 };
    let table_end = 8 + count * stride;
    if table_end > len {
        return Ok(false);
    }
    for entry in 0..count {
        file.seek(SeekFrom::Start(8 + entry * stride))?;
        file.read_exact(&mut header[..stride as usize])?;
        if !compatible(be32(&header[..4]), be32(&header[4..8])) {
            continue;
        }
        let (offset, size) = if wide {
            (be64(&header[8..16]), be64(&header[16..24]))
        } else {
            (
                u64::from(be32(&header[8..12])),
                u64::from(be32(&header[12..16])),
            )
        };
        if offset >= table_end && size >= 32 && size <= len.saturating_sub(offset) {
            file.seek(SeekFrom::Start(offset))?;
            file.read_exact(&mut header)?;
            if executable(&header) {
                return Ok(true);
            }
        }
    }
    Ok(false)
}

fn executable_on(path: &Path, architecture: &str) -> bool {
    let mode_ok = path
        .symlink_metadata()
        .is_ok_and(|m| m.is_file() && m.permissions().mode() & 0o111 != 0);
    mode_ok && macho_executable(path, architecture).unwrap_or(false)
}

fn verify_executable(path: &Path, component: &str) -> Result<(), String> {
    if executable_on(path, arch()) {
        Ok(())
    } else {
        Err(format!(
            "downloaded {component} is not a runnable {} Mach-O executable",
            arch()
        ))
    }
}

fn verify_code(path: &Path, requirement: &str, deep: bool) -> Result<(), String> {
    let mut args = vec!["--verify", "--strict"];
    if deep {
        args.push("--deep");
    }
    let path = path.to_string_lossy();
    let requirement = format!("={requirement}");
    args.extend(["-R", &requirement, &path]);
    sh("/usr/bin/codesign", &args).map(|_| ())
}

fn signing_team(details: &str) -> Result<Option<&str>, String> {
    let mut teams = details
        .lines()
        .filter_map(|l| l.strip_prefix("TeamIdentifier="));
    let team = teams
        .next()
        .ok_or("code signature does not report a Team ID")?;
    let adhoc = details.lines().any(|line| line == "Signature=adhoc");
    if teams.next().is_none() {
        if adhoc && team == "not set" {
            return Ok(None);
        }
        if !adhoc
            && team.len() == 10
            && team
                .bytes()
                .all(|c| c.is_ascii_uppercase() || c.is_ascii_digit())
        {
            return Ok(Some(team));
        }
    }
    Err("code signature has inconsistent Team ID metadata".into())
}

fn code_details(path: &Path) -> Result<String, String> {
    let out = Command::new("/usr/bin/codesign")
        .args(["-d", "--verbose=4"])
        .arg(path)
        .output()
        .map_err(|e| e.to_string())?;
    let details = String::from_utf8_lossy(&out.stderr).into_owned();
    if out.status.success() {
        Ok(details)
    } else {
        Err(details.trim().into())
    }
}

fn developer_id_requirement(team: &str) -> String {
    format!("anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = \"{team}\"")
}

fn designation(path: &Path) -> Result<String, String> {
    let requirements = sh("/usr/bin/codesign", &["-d", "-r-", &path.to_string_lossy()])?;
    requirements
        .lines()
        .find_map(|line| line.trim_start_matches("# ").strip_prefix("designated => "))
        .filter(|r| !r.trim().is_empty())
        .map(str::to_owned)
        .ok_or_else(|| format!("Could not read the signing identity of {}", path.display()))
}

fn match_signer(
    previous: &Path,
    candidate: &Path,
    details: impl Fn(&Path) -> Result<String, String>,
    designation: impl Fn(&Path) -> Result<String, String>,
    verify: impl Fn(&Path, &str) -> Result<(), String>,
) -> Result<(), String> {
    let prior_details = details(previous)?;
    let Some(team) = signing_team(&prior_details)? else {
        return Ok(());
    };
    let requirement = developer_id_requirement(team);
    for path in [
        previous.to_path_buf(),
        previous.join(HELPER),
        candidate.to_path_buf(),
        candidate.join(HELPER),
    ] {
        if signing_team(&details(&path)?)? != Some(team) {
            return Err(format!(
                "{} must have Developer ID Application Team ID {team}",
                path.display()
            ));
        }
        verify(&path, &requirement).map_err(|e| {
            format!(
                "{} must be signed with Developer ID Application Team ID {team}: {e}",
                path.display()
            )
        })?;
    }
    for (old, new) in [(previous, candidate), (candidate, previous)] {
        let identity = designation(old)?;
        verify(new, &identity).map_err(|e| {
            format!("This update would change Zwei’s macOS permission identity. The installed copy was kept. {e}")
        })?;
    }
    Ok(())
}

fn verify_installed(app: &Path) -> Result<(), String> {
    let id =
        bundle_id(app).ok_or_else(|| format!("{} is not a recognized Zwei app", app.display()))?;
    verify_code(app, &format!("identifier \"{id}\""), true)
        .map_err(|e| format!("could not verify installed Zwei at {}: {e}", app.display()))
}

fn previous_is_damaged(app: &Path, updating: bool) -> Result<bool, String> {
    match verify_installed(app) {
        Ok(()) => Ok(false),
        Err(e) if updating => Err(format!(
            "The installed app could not be verified. Reinstall Zwei manually before updating. {e}"
        )),
        Err(_) => Ok(true),
    }
}

fn verify_bundle(app: &Path, advertised: &str) -> Result<(), String> {
    for dir in ["Contents", "Contents/MacOS", "Contents/Helpers"] {
        if !app.join(dir).symlink_metadata().is_ok_and(|m| m.is_dir()) {
            return Err(format!("Missing or linked bundle folder {dir}."));
        }
    }
    if !app
        .join("Contents/Info.plist")
        .symlink_metadata()
        .is_ok_and(|m| m.is_file())
        || plist_value(app, "CFBundleExecutable")? != "Zwei"
    {
        return Err("Invalid Zwei Info.plist.".into());
    }
    if plist_value(app, "CFBundleIdentifier")? != BUNDLE_ID {
        return Err("downloaded app has a different bundle identifier".into());
    }
    let version = plist_value(app, "CFBundleShortVersionString")
        .map_err(|e| format!("could not read downloaded app version: {e}"))?;
    let expected = release_version(advertised);
    if version.is_empty() || version != expected {
        return Err(format!(
            "release advertises {expected}, but the downloaded app is version {version}"
        ));
    }
    verify_executable(&app.join("Contents/MacOS/Zwei"), "Zwei app")?;
    verify_executable(&app.join(HELPER), "Zwei CLI helper")?;
    verify_code(
        &app.join(HELPER),
        &format!("identifier \"{BUNDLE_ID}\""),
        false,
    )?;
    verify_code(app, &format!("identifier \"{BUNDLE_ID}\""), true)
}

pub const UPDATE_ERROR: &str = "update-error";

pub fn report_update_error(paths: &Paths, error: &str) {
    let _ = std::fs::create_dir_all(&paths.data);
    let note = paths.data.join(UPDATE_ERROR);
    if note.symlink_metadata().is_ok_and(|m| !m.is_file()) {
        return;
    }
    if let Ok(stage) = Stage::in_dir(&paths.data) {
        let file = stage.0.join(UPDATE_ERROR);
        if std::fs::write(&file, error).is_ok() {
            let _ = std::fs::rename(&file, note);
        }
    }
}

pub fn install(
    paths: &Paths,
    rel: &Release,
    dir: Option<PathBuf>,
    relaunch: bool,
    expected: Option<&str>,
) -> Result<JV, String> {
    if via_brew() {
        return Err("Homebrew manages a Zwei installation. Run brew upgrade --cask zwei.".into());
    }
    match &rel.asset {
        ReleaseAsset::Archive { url, sha256 } => {
            install_archive(paths, rel, url, sha256, dir, relaunch, expected)
        }
        ReleaseAsset::Source(_) => build_from_source(rel, dir, relaunch, expected),
        ReleaseAsset::Missing(why) => Err(why.clone()),
    }
}

pub fn update(paths: &Paths, rel: &Release, relaunch: bool, report: bool) -> Result<JV, String> {
    std::fs::create_dir_all(&paths.data).map_err(|e| e.to_string())?;
    let _lock = lock(&paths.data.join("update.lock")).inspect_err(|e| {
        if report {
            report_update_error(paths, e);
        }
    })?;
    let note = paths.data.join(UPDATE_ERROR);
    if note.symlink_metadata().is_ok_and(|m| m.is_file()) {
        let _ = std::fs::remove_file(note);
    }
    install(paths, rel, None, relaunch, Some(zwei_core::VERSION)).inspect_err(|e| {
        if report {
            report_update_error(paths, e);
        }
    })
}

fn lock(path: &Path) -> Result<std::fs::File, String> {
    let file = std::fs::OpenOptions::new()
        .create(true)
        .truncate(false)
        .custom_flags(libc::O_NOFOLLOW | libc::O_NONBLOCK)
        .write(true)
        .open(path)
        .map_err(|e| format!("{}: {e}", path.display()))?;
    exclusive(file)
}

fn exclusive(file: std::fs::File) -> Result<std::fs::File, String> {
    use std::os::fd::AsRawFd;
    if unsafe { libc::flock(file.as_raw_fd(), libc::LOCK_EX | libc::LOCK_NB) } != 0 {
        return Err("Another Zwei update is running. Wait for it to finish.".into());
    }
    Ok(file)
}

fn archive_cache() -> Option<(PathBuf, std::fs::File)> {
    let home = home()?.canonicalize().ok()?;
    let dir = home.join(ARCHIVE_CACHE);
    if dir
        .ancestors()
        .take_while(|p| *p != home)
        .any(Path::is_symlink)
    {
        return None;
    }
    if !dir.exists() {
        std::fs::DirBuilder::new()
            .recursive(true)
            .mode(0o700)
            .create(&dir)
            .ok()?;
    }
    let meta = dir.symlink_metadata().ok()?;
    if !meta.is_dir() || meta.uid() != unsafe { libc::geteuid() } || meta.mode() & 0o077 != 0 {
        return None;
    }
    let lock = lock(&dir.join("download.lock")).ok()?;
    Some((dir, lock))
}

fn download_archive(url: &str, sha256: &str, dest: &Path) -> Result<(), String> {
    let size_limit = ARCHIVE_LIMIT.to_string();
    curl(
        url,
        &["--max-filesize", &size_limit, "-o", &dest.to_string_lossy()],
    )
    .map_err(|e| format!("download failed: {e}"))?;
    verify(dest, sha256)
}

fn unpack_archive(archive: &Path, target: &Path) -> Result<(), String> {
    sh(
        "/usr/bin/tar",
        &[
            "-xzf",
            &archive.to_string_lossy(),
            "-C",
            &target.to_string_lossy(),
        ],
    )
    .map(|_| ())
}

fn release_archive(url: &str, sha256: &str, target: &Path) -> Result<(), String> {
    let archive = target.join("zwei.tar.gz");
    if let Some((dir, _lock)) = archive_cache() {
        let cached = dir.join("release.tar.gz");

        if cached
            .symlink_metadata()
            .is_ok_and(|m| m.is_file() && m.len() <= ARCHIVE_LIMIT)
            && verify(&cached, sha256).is_ok()
        {
            return unpack_archive(&cached, target);
        }
        download_archive(url, sha256, &archive)?;
        if let Ok(stage) = Stage::in_dir(&dir) {
            let partial = stage.0.join("release.partial");
            if std::fs::copy(&archive, &partial).is_ok() {
                let _ = std::fs::rename(&partial, &cached);
            }
        }
    } else {
        download_archive(url, sha256, &archive)?;
    }
    unpack_archive(&archive, target)
}

fn install_archive(
    paths: &Paths,
    rel: &Release,
    url: &str,
    sha256: &str,
    dir: Option<PathBuf>,
    relaunch: bool,
    expected: Option<&str>,
) -> Result<JV, String> {
    let stage = Stage::in_dir(&std::env::temp_dir())?;
    let tmp = &stage.0;
    release_archive(url, sha256, tmp)?;
    let new_app = tmp.join("Zwei.app");
    if !new_app.symlink_metadata().is_ok_and(|m| m.is_dir())
        || !new_app.join("Contents/MacOS/Zwei").is_file()
    {
        return Err("archive does not contain Zwei.app".into());
    }
    install_bundle(
        paths,
        &new_app,
        &rel.version,
        dir,
        relaunch,
        false,
        expected,
    )
}

fn absolute(dir: PathBuf) -> Result<PathBuf, String> {
    Ok(std::env::current_dir()
        .map_err(|e| e.to_string())?
        .join(dir))
}

fn source_install_allowed(target: &Path, updating: bool) -> Result<(), String> {
    if target.file_name().is_none_or(|name| name != "Zwei.app") {
        return Err("Rename the installed app to Zwei.app before updating from source.".into());
    }
    if target
        .symlink_metadata()
        .is_err_and(|e| e.kind() == std::io::ErrorKind::NotFound)
    {
        return Ok(());
    }
    if !previous_is_damaged(target, updating)? && signing_team(&code_details(target)?)?.is_some() {
        return Err("This installation is signed. Wait for a signed release for this Mac.".into());
    }
    Ok(())
}

fn build_from_source(
    rel: &Release,
    dir: Option<PathBuf>,
    relaunch: bool,
    expected: Option<&str>,
) -> Result<JV, String> {
    let page = rel.source_url().ok_or("release has no source page")?;
    let (repo, tag) = page
        .strip_prefix("https://github.com/")
        .and_then(|p| p.split_once("/releases/tag/"))
        .ok_or("release has no source page")?;
    if !valid_tag(tag) {
        return Err(format!("Zwei {} has an invalid release tag.", rel.version));
    }
    let trusted = nonblank(DEFAULT_REPO).unwrap_or(OFFICIAL_REPO);
    if repo != trusted {
        return Err(format!(
            "Zwei {} requires a different source repository ({repo}). Check the update feed or visit {page}.",
            rel.version
        ));
    }
    let dir = match dir {
        Some(dir) => absolute(dir)?,
        None => {
            if let Some(app) = managed_app() {
                source_install_allowed(&app, expected.is_some())?;
                app.parent()
                    .ok_or("invalid installation directory")?
                    .to_path_buf()
            } else {
                default_install_dir()?
            }
        }
    };
    let target = dir.join("Zwei.app");
    source_install_allowed(&target, expected.is_some())?;
    let stage = Stage::in_dir(&std::env::temp_dir())?;
    let script = stage.0.join("install.sh");
    let url = format!("https://raw.githubusercontent.com/{repo}/{tag}/site/install.sh");
    curl(
        &url,
        &["--max-filesize", "1048576", "-o", &script.to_string_lossy()],
    )
    .map_err(|e| format!("could not download the installer: {e}"))?;
    let mut cmd = Command::new("/bin/sh");
    cmd.arg(&script)
        .arg("--non-interactive")
        .args(["--repo", repo, "--tag", tag, "--dir"])
        .arg(&dir)
        .stdout(Stdio::from(std::io::stderr()));
    if let Some(v) = expected {
        cmd.env("ZWEI_UPDATING_FROM", v);
    }
    if !relaunch {
        cmd.arg("--no-launch");
    }
    let status = cmd
        .status()
        .map_err(|e| format!("could not run the installer: {e}"))?;
    if !status.success() {
        if verify_bundle(&target, &rel.version).is_ok() {
            return Err(format!("Zwei {} is installed. Check ~/Library/Logs/Zwei/install.log and open {} in Finder.", rel.version, target.display()));
        }
        return Err("The update did not finish. See ~/Library/Logs/Zwei/install.log, then run zwei update again.".into());
    }
    verify_bundle(&target, &rel.version)?;
    Ok(json!({ "version": rel.version, "app": target }))
}

pub fn install_local(
    paths: &Paths,
    source: &Path,
    dir: Option<PathBuf>,
    launch: bool,
) -> Result<JV, String> {
    if !source.symlink_metadata().is_ok_and(|m| m.is_dir()) {
        return Err("Choose a local Zwei.app bundle.".into());
    }
    let stage = Stage::in_dir(&std::env::temp_dir())?;
    let app = stage.0.join("Zwei.app");
    sh(
        "/usr/bin/ditto",
        &[&source.to_string_lossy(), &app.to_string_lossy()],
    )?;
    install_bundle(
        paths,
        &app,
        zwei_core::VERSION,
        dir,
        launch,
        true,
        std::env::var("ZWEI_UPDATING_FROM").ok().as_deref(),
    )
}

fn default_install_dir() -> Result<PathBuf, String> {
    let sys = PathBuf::from("/Applications");
    if writable(&sys) {
        Ok(sys)
    } else {
        home()
            .map(|home| home.join("Applications"))
            .ok_or_else(|| "choose an installation directory with --dir".into())
    }
}

fn install_bundle(
    paths: &Paths,
    new_app: &Path,
    version: &str,
    dir: Option<PathBuf>,
    relaunch: bool,
    local: bool,
    expected: Option<&str>,
) -> Result<JV, String> {
    verify_bundle(new_app, version)?;
    let installed = if dir.is_some() {
        None
    } else if local {
        default_apps(home().as_deref())
            .into_iter()
            .find(|p| bundle_id(p).is_some())
    } else {
        managed_app()
    };
    let target = if let Some(dir) = dir {
        absolute(dir)?.join("Zwei.app")
    } else if let Some(app) = installed {
        app
    } else {
        default_install_dir()?.join("Zwei.app")
    };
    let target_dir = target.parent().ok_or("invalid installation directory")?;
    std::fs::create_dir_all(target_dir).map_err(|e| e.to_string())?;
    let _destination = exclusive(std::fs::File::open(target_dir).map_err(|e| e.to_string())?)?;
    if via_brew() && target.exists() {
        let is_default = target.canonicalize().is_ok_and(|target| {
            default_apps(home().as_deref())
                .iter()
                .any(|app| app.canonicalize().is_ok_and(|app| app == target))
        });
        if is_default {
            return Err(
                "Homebrew manages a Zwei installation. Run brew upgrade --cask zwei.".into(),
            );
        }
    }
    let mut damaged = false;
    let previous = match target.symlink_metadata() {
        Ok(meta) => {
            bundle_id(&target)
                .ok_or_else(|| format!("{} is not Zwei; move it away first", target.display()))?;
            damaged = previous_is_damaged(&target, expected.is_some())?;
            if !damaged
                || code_details(&target).is_ok_and(|d| signing_team(&d).is_ok_and(|t| t.is_some()))
            {
                match_signer(&target, new_app, code_details, designation, |p, req| {
                    verify_code(p, req, false)
                })?;
            }
            Some(meta)
        }
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => None,
        Err(e) => return Err(format!("{}: {e}", target.display())),
    };
    if !writable(target_dir) || previous.is_some() && !can_write(&target) {
        return Err(format!(
            "Can't replace {}. Choose another folder with --dir, or fix its permissions.",
            target.display()
        ));
    }
    let previous_version = previous
        .as_ref()
        .and_then(|_| plist_value(&target, "CFBundleShortVersionString").ok());
    if let Some(current) = expected {
        if previous.is_some() && previous_version.as_deref() != Some(current) {
            return Err("The installed version changed. Run Check for Updates again.".into());
        }
        if newer(current, version) {
            return Err("Refusing to downgrade Zwei.".into());
        }
    }
    let was = running(paths);
    let gui = stopped(paths)?;
    let old = match swap(new_app, &target, previous.as_ref(), version) {
        Ok(stage) => stage,
        Err(e) => {
            drop(gui);
            if was && previous.is_some() {
                let _ = launch(paths, &target);
            }
            return Err(e);
        }
    };
    let backup = paths.migrate_config(version, previous_version.as_deref());
    let cli = link_cli(&target, local);
    drop(gui);
    let finish = || {
        let backup = backup.map_err(|e| {
            format!(
                "Could not reset the old configuration. Check {} and try again. {e}",
                paths.config.display()
            )
        })?;
        if let Some(path) = &backup {
            eprintln!("Previous Zwei configuration saved in {}", path.display());
        }
        if relaunch {
            launch(paths, &target)?;
        }
        Ok(json!({ "version": version, "app": target, "cli": cli, "config_backup": backup }))
    };
    let result: Result<JV, String> = finish();
    if damaged && result.is_ok() {
        eprintln!("Previous damaged bundle kept in {}", old.keep().display());
        return result;
    }
    result.map_err(|e: String| {
        let mut msg = format!("Zwei {version} was installed at {}. {e}", target.display());
        if previous.is_some() {
            msg.push_str(&format!(
                " Your previous app is in {}.",
                old.keep().display()
            ));
        }
        msg
    })
}

fn trash_name(bin: &Path, stamp: u64, app: bool) -> PathBuf {
    let extension = if app { ".app" } else { "" };
    (0..)
        .map(|n| {
            bin.join(if n == 0 {
                format!("Zwei {stamp}{extension}")
            } else {
                format!("Zwei {stamp} {n}{extension}")
            })
        })
        .find(|p| p.symlink_metadata().is_err())
        .unwrap()
}

fn trash(app: &Path, home: Option<&Path>) -> Result<(), String> {
    let fail = |e: String| {
        format!(
            "Could not move {} to the Trash ({e}). Move it there yourself.",
            app.display()
        )
    };
    let bin = home.ok_or("HOME is not set")?.join(".Trash");
    let _ = std::fs::create_dir(&bin);
    let stamp = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map_or(0, |d| d.as_secs());
    if !bin
        .symlink_metadata()
        .is_ok_and(|m| m.is_dir() && m.uid() == unsafe { libc::geteuid() })
    {
        return Err(fail("invalid Trash folder".into()));
    }
    rename_bundle(
        app,
        &trash_name(&bin, stamp, app.extension().is_some_and(|s| s == "app")),
        libc::RENAME_EXCL,
    )
    .map_err(|e| fail(e.to_string()))
}

fn owned_profile(path: &Path, home: Option<&Path>, xdg: &str, fallback: &str) -> bool {
    let base = std::env::var_os(xdg)
        .map(PathBuf::from)
        .filter(|p| p.is_absolute())
        .or_else(|| home.map(|p| p.join(fallback)));
    if !path.symlink_metadata().is_ok_and(|m| m.is_dir()) {
        return false;
    }
    let Ok(real) = path.canonicalize() else {
        return false;
    };
    if real.parent().is_none()
        || home
            .and_then(|p| p.canonicalize().ok())
            .is_some_and(|h| h.starts_with(&real))
    {
        return false;
    }
    if path
        .ancestors()
        .take_while(|p| p.parent().is_some_and(|q| q.parent().is_some()))
        .any(Path::is_symlink)
    {
        return false;
    }
    let default = base.is_some_and(|base| base.join("zwei") == path);
    let (initialized, entries): (bool, &[&str]) = if xdg == "XDG_CONFIG_HOME" {
        let stamped = ["CLAUDE.md", "AGENTS.md"].iter().any(|name| {
            let mut text = String::new();
            path.join(name)
                .symlink_metadata()
                .is_ok_and(|m| m.is_file())
                && std::fs::File::open(path.join(name))
                    .and_then(|f| f.take(131_072).read_to_string(&mut text))
                    .is_ok()
                && zwei_core::runtime::pristine(&text)
        });
        (
            (stamped || default && path.join(".zwei-0.3.0").is_file())
                && path.join("init.lua").is_file(),
            &[
                "init.lua",
                "init.lua.bak",
                ".zwei-0.3.0",
                "AGENTS.md",
                "CLAUDE.md",
                "flows",
                ".luarc.json",
                ".zed",
            ],
        )
    } else {
        (
            path.join("types")
                .symlink_metadata()
                .is_ok_and(|m| m.is_dir())
                && ["types/zwei.lua", "types/.runtime.stamp"]
                    .iter()
                    .all(|p| path.join(p).symlink_metadata().is_ok_and(|m| m.is_file())),
            &[
                "types",
                "plugins",
                "state",
                "store",
                "source",
                "packages.lock.json",
                "update-url",
                "update.lock",
                UPDATE_ERROR,
                "pads",
                "nl-embed.bin",
                "work-log.md",
                "zwei.log",
                "zwei.log.1",
                "zwei.lock",
                "zwei.sock",
            ],
        )
    };
    initialized
        && std::fs::read_dir(path).is_ok_and(|mut items| {
            items.all(|entry| {
                entry.is_ok_and(|e| {
                    e.file_name().to_str().is_some_and(|name| {
                        entries.contains(&name) || name.starts_with("nowplaying-")
                    })
                })
            })
        })
}

pub fn uninstall(paths: &Paths, purge: bool) -> Result<JV, String> {
    let app = managed_app();
    let home = home();
    let defaults = default_apps(home.as_deref());
    let local_only = app.as_ref().is_none_or(|p| !defaults.contains(p));
    if !local_only && via_brew() {
        return Err("Zwei was installed with Homebrew. Run `brew uninstall --cask zwei`.".into());
    }
    let _destination = app
        .as_deref()
        .and_then(Path::parent)
        .map(|p| exclusive(std::fs::File::open(p).map_err(|e| e.to_string())?))
        .transpose()?;
    let admitted = app.as_slice();
    let links = cli_locations(home.as_deref(), false)
        .into_iter()
        .filter_map(|path| {
            let meta = path.symlink_metadata().ok()?;
            owned_cli(&path, &meta, admitted).then_some((path, meta))
        })
        .collect::<Vec<_>>();
    if let Some(app) = app.as_deref().filter(|_| running(paths)) {
        let version = plist_value(app, "CFBundleShortVersionString")?;
        let wait = Some(Duration::from_secs(3));
        let status = zwei_core::ipc::request(paths, "status", JV::Null, wait)
            .ok()
            .flatten();
        if !status.is_some_and(|s| serving(&s, &app.join("Contents/MacOS/Zwei"), &version)) {
            return Err("Quit the running copy of Zwei and retry uninstalling this copy.".into());
        }
        if !profile_override() {
            let _ = zwei_core::ipc::request(
                paths,
                "eval",
                json!({ "code": "return _zwei_native.host('login.unregister', {})" }),
                wait,
            );
        }
    }
    let _gui = ((paths.data.join("zwei.lock").exists() || running(paths))
        && (app.is_some() || purge))
        .then(|| stopped(paths))
        .transpose()?;
    let mut removed = Vec::new();
    let mut retained = Vec::new();
    if let Some(app) = app {
        if bundle_id(&app).is_none() {
            return Err("The selected app changed. Try again.".into());
        }
        trash(&app, home.as_deref())?;
        removed.push(app.to_string_lossy().into_owned());
        if let Some(home) = &home {
            completions(home, local_only, false, &mut removed);
        }
    }
    if purge {
        for (d, xdg, fallback) in [
            (&paths.data, "XDG_DATA_HOME", ".local/share"),
            (&paths.config, "XDG_CONFIG_HOME", ".config"),
        ] {
            if d.symlink_metadata()
                .is_err_and(|e| e.kind() == std::io::ErrorKind::NotFound)
            {
                continue;
            }
            if owned_profile(d, home.as_deref(), xdg, fallback) {
                match trash(d, home.as_deref()) {
                    Ok(()) => removed.push(d.to_string_lossy().into_owned()),
                    Err(e) => {
                        eprintln!("{e}");
                        retained.push(d.to_string_lossy().into_owned());
                    }
                }
            } else {
                eprintln!(
                    "Kept {}. The directory could contain files from another application.",
                    d.display()
                );
                retained.push(d.to_string_lossy().into_owned());
            }
        }
        if retained.is_empty() && !local_only && !profile_override() {
            let _ = sh("/usr/bin/defaults", &["delete", BUNDLE_ID]);
        }
    }
    for (path, meta) in links {
        if unchanged(&path, &meta) && std::fs::remove_file(&path).is_ok() {
            removed.push(path.to_string_lossy().into_owned());
        }
    }
    let mut result = json!({ "removed": removed });
    if !retained.is_empty() {
        result["retained"] = json!(retained);
    }
    Ok(result)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;
    use std::os::unix::fs::symlink;

    const SIGNED: &str = "Signature size=8472\nTeamIdentifier=AB123CD456\n";
    const LOCAL: &str = "Signature=adhoc\nTeamIdentifier=not set\n";

    #[test]
    fn damaged_bundles_require_a_deliberate_reinstall() {
        let root = Stage::in_dir(&std::env::temp_dir()).unwrap();
        let app = root.0.join("Zwei.app");
        source_install_allowed(&app, true).unwrap();
        fs::create_dir_all(app.join("Contents/MacOS")).unwrap();
        fs::write(app.join("Contents/MacOS/Zwei"), "broken").unwrap();
        fs::write(
            app.join("Contents/Info.plist"),
            format!("<plist><dict><key>CFBundleIdentifier</key><string>{BUNDLE_ID}</string></dict></plist>"),
        )
        .unwrap();
        assert_eq!(bundle_id(&app).as_deref(), Some(BUNDLE_ID));
        assert!(previous_is_damaged(&app, true)
            .unwrap_err()
            .contains("Reinstall"));
        assert!(source_install_allowed(&app, true).is_err());
        assert!(previous_is_damaged(&app, false).unwrap());
        source_install_allowed(&app, false).unwrap();
    }

    #[test]
    fn signed_updates_require_the_same_verified_team_on_both_apps_and_helpers() {
        let old = Path::new("installed.app");
        let new = Path::new("update.app");
        let signed = |_: &Path| Ok(SIGNED.to_owned());
        let valid = |_: &Path, _: &str| Ok(());
        let identity = |_: &Path| Ok("designated identity".into());
        match_signer(old, new, signed, identity, valid).unwrap();

        for required in [
            old.to_owned(),
            old.join(HELPER),
            new.to_owned(),
            new.join(HELPER),
        ] {
            let verify = |path: &Path, req: &str| {
                assert!(req.contains("anchor apple generic"));
                assert!(req.contains("1.2.840.113635.100.6.1.13"));
                assert!(req.contains("subject.OU] = \"AB123CD456\""));
                if path == required {
                    Err("invalid certificate".into())
                } else {
                    Ok(())
                }
            };
            assert!(match_signer(old, new, signed, identity, verify)
                .unwrap_err()
                .contains("invalid certificate"));
            for details in ["", "TeamIdentifier=XY987ZY654", LOCAL] {
                if required == old && details == LOCAL {
                    continue;
                }
                let changed = |p: &Path| Ok(if p == required { details } else { SIGNED }.into());
                assert!(match_signer(old, new, changed, identity, valid).is_err());
            }
        }
    }

    #[test]
    fn signed_updates_must_keep_the_apps_designated_requirement_in_both_directions() {
        let old = Path::new("installed.app");
        let new = Path::new("update.app");
        let signed = |_: &Path| Ok(SIGNED.to_owned());
        let identity = |p: &Path| Ok(p.display().to_string());
        for (app, required) in [(old, new), (new, old)] {
            let verify = |path: &Path, req: &str| {
                if path == app && req == required.to_string_lossy() {
                    Err("different identity".into())
                } else {
                    Ok(())
                }
            };
            assert!(match_signer(old, new, signed, identity, verify)
                .unwrap_err()
                .contains("different identity"));
        }
    }

    #[test]
    fn only_explicit_local_signatures_have_no_team_to_pin() {
        let old = Path::new("source-build.app");
        match_signer(
            old,
            Path::new("new.app"),
            |_| Ok(LOCAL.into()),
            |_| unreachable!(),
            |_, _| unreachable!(),
        )
        .unwrap();
        for malformed in [
            "TeamIdentifier=not set",
            "Signature=adhoc\nTeamIdentifier=AB123CD456",
            "TeamIdentifier=AB123CD456\nTeamIdentifier=AB123CD456",
            "TeamIdentifier=bad",
        ] {
            assert!(signing_team(malformed).is_err());
        }
        assert!(match_signer(
            old,
            Path::new("new.app"),
            |_| Err("cannot inspect signature".into()),
            |_| unreachable!(),
            |_, _| unreachable!(),
        )
        .is_err());
    }

    #[test]
    fn semantic_versions() {
        let order = [
            "0.2.9",
            "0.2.10",
            "0.3.0-1",
            "0.3.0-beta",
            "0.3.0-rc.2",
            "0.3.0-rc.10",
            "0.3.0",
            "1.0.0",
        ];
        for pair in order.windows(2) {
            assert!(newer(pair[1], pair[0]));
            assert!(!newer(pair[0], pair[1]));
        }
        assert!(!newer("0.3.0+2", "0.3.0+1"));
        for invalid in [
            "0.3",
            "00.3.0",
            "1.x.3",
            "1.2.3-",
            "1.2.3-rc..1",
            "1.2.3-01",
            "1.2.3+a+b",
            "vv1.0.0",
        ] {
            assert!(manifest_release("", &json!({"version":invalid}), |_| unreachable!()).is_err());
        }
    }

    #[test]
    fn exact_release_pair() {
        let name = format!("Zwei-0.3.0-macos-{}.tar.gz", arch());
        let sha = "a".repeat(64);
        let file =
            |s: &str| json!({"name":s, "browser_download_url":format!("https://example.org/{s}")});
        let mut manifest = json!({"tag_name":"v0.3.0", "html_url":"https://github.com/quarried/zwei/releases/tag/v0.3.0",
            "assets":[file(&format!("other-{name}")),file(&format!("other-{name}.sha256"))]});
        let source = manifest_release("", &manifest, |_| unreachable!()).unwrap();
        assert!(source.source_url().is_some());
        manifest["assets"][0] = file(&name);
        let missing = manifest_release("", &manifest, |_| unreachable!()).unwrap();
        assert!(missing.unavailable().unwrap().contains("SHA-256"));
        manifest["assets"][1] = file(&format!("{name}.sha256"));
        let rel = manifest_release("", &manifest, |url| {
            assert_eq!(url, format!("https://example.org/{name}.sha256"));
            Ok(format!("{sha}  {name}\n"))
        })
        .unwrap();
        assert!(
            matches!(rel.asset,ReleaseAsset::Archive { url, sha256 } if url.ends_with(&name) && sha256 == sha)
        );
        for bad in [
            format!("{sha}  other.tar.gz"),
            format!("{sha}\n{sha}"),
            "123".into(),
        ] {
            assert!(manifest_release("", &manifest, |_| Ok(bad.clone())).is_err());
        }
        manifest["assets"].as_array_mut().unwrap().push(file(&name));
        assert!(manifest_release("", &manifest, |_| unreachable!()).is_err());
    }

    #[test]
    fn custom_feed_prefers_matching_archive() {
        let feed = "https://example.org/releases/latest.json";
        let mut body = json!({"version":"0.3.0","source":"https://github.com/quarried/zwei/releases/tag/v0.3.0",
            "assets": { (arch()): {"url":"zwei.tar.gz","sha256":"f".repeat(64)} }});
        let rel = manifest_release(feed, &body, |_| unreachable!()).unwrap();
        assert!(
            matches!(rel.asset,ReleaseAsset::Archive {url, ..} if url=="https://example.org/releases/zwei.tar.gz")
        );
        body["assets"][arch()]["url"] = json!("http://example.org/zwei.tar.gz");
        assert!(manifest_release(feed, &body, |_| unreachable!()).is_err());
    }

    #[test]
    fn only_expected_gui_is_ready() {
        let exe = std::env::current_exe().unwrap();
        let mut status = json!({"version":"0.3.0","pid":std::process::id(),"headless":false});
        assert!(serving(&status, &exe, "0.3.0"));
        assert!(!serving(&status, &exe, "0.2.1"));
        assert!(!serving(&status, Path::new("/dev/null"), "0.3.0"));
        status["headless"] = json!(true);
        assert!(!serving(&status, &exe, "0.3.0"));
    }

    #[test]
    fn completion_ownership() {
        let root = Stage::in_dir(&std::env::temp_dir()).unwrap();
        let dir = root.0.join(".config/fish/completions");
        fs::create_dir_all(&dir).unwrap();
        let path = dir.join("zwei.fish");
        let user = root.0.join("mine");
        fs::write(&user, "mine").unwrap();
        symlink(&user, &path).unwrap();
        let mut removed = vec![];
        for install in [true, false] {
            completions(&root.0, true, install, &mut removed);
        }
        assert!(path.is_symlink() && removed.is_empty());
        assert_eq!(fs::read_to_string(&user).unwrap(), "mine");
        fs::remove_file(&path).unwrap();
        completions(&root.0, true, true, &mut removed);
        assert!(path.is_file());
        fs::write(&path, "edited").unwrap();
        completions(&root.0, true, false, &mut removed);
        assert_eq!(fs::read_to_string(&path).unwrap(), "edited");
        fs::remove_file(&path).unwrap();
        completions(&root.0, true, true, &mut removed);
        completions(&root.0, true, false, &mut removed);
        assert!(!path.exists());
        assert_eq!(removed.len(), 1);
    }

    #[test]
    fn prior_bundle_survives_until_readiness() {
        let root = Stage::in_dir(&std::env::temp_dir()).unwrap();
        let target = root.0.join("Zwei.app");
        let source = root.0.join("incoming");
        fs::create_dir(&target).unwrap();
        fs::create_dir(&source).unwrap();
        fs::write(target.join("version"), "previous").unwrap();
        fs::write(source.join("version"), "new").unwrap();
        let previous = target.metadata().unwrap();
        let old = swap(&source, &target, Some(&previous), "0.3.0").unwrap();
        assert_eq!(fs::read_to_string(target.join("version")).unwrap(), "new");
        let backup = old.keep();
        assert_eq!(
            fs::read_to_string(backup.join("Zwei.app/version")).unwrap(),
            "previous"
        );
    }

    #[test]
    fn replaced_stage_is_left_alone() {
        let root = Stage::in_dir(&std::env::temp_dir()).unwrap();
        let stage = Stage::in_dir(&root.0).unwrap();
        let name = stage.0.clone();
        fs::rename(&name, root.0.join("moved")).unwrap();
        fs::create_dir(&name).unwrap();
        drop(stage);
        assert!(name.is_dir());
    }

    #[test]
    fn destination_lock_and_stale_swap() {
        let root = Stage::in_dir(&std::env::temp_dir()).unwrap();
        let _guard = exclusive(fs::File::open(&root.0).unwrap()).unwrap();
        assert!(exclusive(fs::File::open(&root.0).unwrap()).is_err());
        let target = root.0.join("old");
        let source = root.0.join("new");
        fs::create_dir(&target).unwrap();
        fs::create_dir(&source).unwrap();
        let before = target.metadata().unwrap();
        fs::rename(&target, root.0.join("moved")).unwrap();
        fs::create_dir(&target).unwrap();
        fs::write(target.join("mine"), "mine").unwrap();
        assert!(swap(&source, &target, Some(&before), "0.3.0").is_err());
        assert!(target.join("mine").is_file());
    }

    #[test]
    fn open_preserves_explicit_profiles_without_overriding_the_home_directory() {
        let mut paths = Paths::discover();
        paths.config = "/some folder/config".into();
        paths.data = "/data".into();
        let app = Path::new("/test path/Zwei.app");
        let failed = open_bundle(app, Some(&paths), |args| {
            assert_eq!(
                args,
                [
                    "-n",
                    "--env",
                    "ZWEI_CONFIG_DIR=/some folder/config",
                    "--env",
                    "ZWEI_DATA_DIR=/data",
                    "/test path/Zwei.app",
                ]
            );
            Err("failed to open".into())
        });
        assert_eq!(failed.unwrap_err(), "failed to open");
        open_bundle(app, None, |args| {
            assert_eq!(args, ["/test path/Zwei.app"]);
            Ok(String::new())
        })
        .unwrap();
    }
}
