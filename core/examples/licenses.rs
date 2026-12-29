//! Writes the page "Licenses" that iOS shows in Settings > Apps > PearPort.
//!
//! Runs on the computer, through "./build.sh licenses". Needed again after every change to
//! the dependencies. With "--check", it only says whether the page is up to date.

use std::{
    collections::{BTreeSet, HashMap},
    error::Error,
    fs,
    path::{Path, PathBuf},
    process::Command,
};

use plist::{Dictionary, Value};

type Result<T> = std::result::Result<T, Box<dyn Error>>;

const TARGET: &str = "aarch64-apple-ios";
/// Libraries inside Rust's standard library. Its folder also has some that only tests use.
const INSIDE_RUST: [&str; 6] = ["cfg-if", "gimli", "hashbrown", "libc", "memchr", "rustc-demangle"];
/// More of them, all under the MIT License. Rust's own list leaves them out.
const UNLISTED_INSIDE_RUST: [(&str, &str); 4] = [
    ("addr2line", "Copyright (c) 2016-2018 The gimli Developers"),
    ("adler2", ""),
    (
        "miniz_oxide",
        "Copyright 2013-2014 RAD Game Tools and Valve Software\n\
         Copyright 2010-2014 Rich Geldreich and Tenacious Software LLC\n\
         Copyright (c) 2017 Frommi\n\
         Copyright (c) 2017-2024 oyvindln",
    ),
    ("object", "Copyright (c) 2015 The Gimli Developers"),
];

struct Library {
    name: String,
    text: String,
}

fn main() -> Result<()> {
    let project = Path::new(env!("CARGO_MANIFEST_DIR")).parent().ok_or("no project folder")?;
    let rust = PathBuf::from(run("rustc", &["--print", "sysroot"])?.trim()).join("share/doc/rust");
    let mit = Mit::new(&fs::read_to_string(rust.join("licenses/MIT.txt"))?)?;

    let mut libraries = linked_libraries(&mit)?;
    libraries.extend(rust_libraries(&fs::read_to_string(rust.join("COPYRIGHT-library.html"))?)?);
    libraries.extend(UNLISTED_INSIDE_RUST.map(|(name, copyright)| Library {
        name: inside_rust(name),
        text: format!("{copyright}\n\n{}", mit.text),
    }));
    libraries.sort_by_key(|library| library.name.to_lowercase());

    let mut groups = vec![group("PearPort", &fs::read_to_string(project.join("LICENSE"))?)];
    let count = libraries.len();
    for Library { name, text } in libraries {
        let notice = match mit.copyright(&text) {
            Some(copyright) if copyright.is_empty() => "MIT License, see the end of this page.".into(),
            Some(copyright) => format!("{copyright}\nMIT License, see the end of this page."),
            None => text,
        };
        groups.push(group(&name, &notice));
    }
    groups.push(group("Rust Standard Library", "Copyright (c) The Rust Project Contributors\nMIT License, see the end of this page."));
    let unicode = fs::read_to_string(rust.join("licenses/Unicode-3.0.txt"))?;
    groups.push(group("Unicode data in the Rust Standard Library", &unicode));
    groups.push(group("MIT License", &mit.text));

    let mut link = Dictionary::new();
    link.insert("Type".into(), "PSChildPaneSpecifier".into());
    link.insert("Title".into(), "Licenses".into());
    link.insert("File".into(), "Licenses".into());

    let folder = project.join("Settings.bundle");
    let is_check = std::env::args().any(|argument| argument == "--check");
    for (file, content) in [("Root.plist", vec![link.into()]), ("Licenses.plist", groups)] {
        let mut page = Dictionary::new();
        page.insert("PreferenceSpecifiers".into(), Value::Array(content));
        let mut data = Vec::new();
        Value::Dictionary(page).to_writer_xml(&mut data)?;
        data.push(b'\n');

        let path = folder.join(file);
        if !is_check {
            fs::create_dir_all(&folder)?;
            fs::write(&path, data)?;
        } else if fs::read(&path).ok() != Some(data) {
            return Err(format!("{file} is out of date. Run: ./build.sh licenses").into());
        }
    }
    println!("Licenses of {count} libraries: {}", if is_check { "up to date" } else { "written" });
    Ok(())
}

/// The standard text, which most libraries only repeat below their own copyright.
struct Mit {
    text: String,
}

impl Mit {
    const START: &str = "Permission is hereby granted";

    fn new(file: &str) -> Result<Self> {
        let start = file.find(Self::START).ok_or("the MIT License has changed")?;
        Ok(Self { text: file[start..].trim().into() })
    }

    /// The lines about the copyright, if the rest is exactly the MIT License.
    fn copyright(&self, text: &str) -> Option<String> {
        let (head, body) = text.split_at(text.find(Self::START)?);
        if words(body) != words(&self.text) {
            return None;
        }
        let mut copyright = Vec::new();
        for line in head.lines().map(str::trim).filter(|line| !line.is_empty()) {
            let lower = line.to_lowercase();
            if lower.starts_with("copyright") {
                // Names and years are the notice. Private addresses don't have to be in the app.
                copyright.push(line.split_once(" <").filter(|(_, rest)| rest.contains('@')).map_or(line, |(name, _)| name));
            } else if !["mit license", "the mit license", "the mit license (mit)", "# mit license"]
                .contains(&lower.as_str())
            {
                return None;
            }
        }
        Some(copyright.join("\n"))
    }
}

/// Without line breaks and the shape of quotation marks.
fn words(text: &str) -> String {
    let plain = text.replace(['“', '”'], "\"").replace(['‘', '’'], "'");
    plain.split_whitespace().collect::<Vec<_>>().join(" ")
}

/// Everything that is linked into the app, but not what only runs during the build.
fn linked_libraries(mit: &Mit) -> Result<Vec<Library>> {
    let cargo = std::env::var("CARGO")?;
    let common = ["--locked", "--manifest-path", concat!(env!("CARGO_MANIFEST_DIR"), "/Cargo.toml")];
    let tree = run(&cargo, &[&["tree"], &common[..], &[
        "--target", TARGET, "--edges", "normal,no-proc-macro", "--prefix", "none", "--no-dedupe",
        "--format", "{p}",
    ]].concat())?;
    // For example "nix v0.31.4". The library of PearPort itself has its folder behind it.
    let linked: BTreeSet<(&str, &str)> = tree
        .lines()
        .filter_map(|line| line.split_once(" v"))
        .map(|(name, rest)| (name, rest.split(' ').next().unwrap_or(rest)))
        .filter(|(name, _)| *name != env!("CARGO_PKG_NAME"))
        .collect();

    let metadata: serde_json::Value = serde_json::from_str(&run(&cargo, &[&["metadata"], &common[..], &[
        "--format-version", "1", "--filter-platform", TARGET,
    ]].concat())?)?;
    let packages: HashMap<(&str, &str), &serde_json::Value> = metadata["packages"]
        .as_array()
        .ok_or("no packages")?
        .iter()
        .filter_map(|package| Some(((package["name"].as_str()?, package["version"].as_str()?), package)))
        .collect();

    linked
        .into_iter()
        .map(|(name, version)| {
            let package = packages.get(&(name, version)).ok_or(format!("{name}: not found"))?;
            Ok(Library { name: format!("{name} {version}"), text: license_text(package, mit)? })
        })
        .collect()
}

fn license_text(package: &serde_json::Value, mit: &Mit) -> Result<String> {
    let name = &package["name"];
    let license = package["license"].as_str().ok_or(format!("{name}: no license"))?;
    let is_mit = license.split([' ', '/', '(', ')']).any(|part| part == "MIT");
    let folder = Path::new(package["manifest_path"].as_str().ok_or("no path")?).parent().ok_or("no folder")?;

    // Libraries from a Git repository can have it one folder up, next to the others.
    let is_git = package["source"].as_str().is_some_and(|source| source.starts_with("git+"));
    let parent = folder.parent().filter(|_| is_git);
    for folder in [Some(folder), parent].into_iter().flatten() {
        if let Some(file) = license_file(folder, is_mit)? {
            return Ok(fs::read_to_string(file)?);
        }
    }
    if license != "MIT" {
        return Err(format!("{name}: no text for {license}").into());
    }
    let authors: Vec<_> = package["authors"].as_array().into_iter().flatten().filter_map(|a| a.as_str()).collect();
    println!("{name} comes without its text. Using the standard one, by {}.", authors.join(", "));
    Ok(format!("Copyright (c) {}\n\n{}", authors.join(", "), mit.text))
}

/// Where there is a choice, the MIT License is taken.
fn license_file(folder: &Path, is_mit: bool) -> Result<Option<PathBuf>> {
    let mut files: Vec<(String, PathBuf)> = fs::read_dir(folder)?
        .filter_map(|entry| entry.ok())
        .map(|entry| (entry.file_name().to_string_lossy().to_lowercase(), entry.path()))
        .filter(|(name, _)| name.starts_with("license") || name.starts_with("licence"))
        .collect();
    files.sort();
    let named = files.iter().position(|(name, _)| is_mit && name.contains("mit"));
    let plain = files.iter().position(|(name, _)| ["license", "licence"].contains(&name.split('.').next().unwrap_or("")));
    Ok(named.or(plain).map(|index| files.swap_remove(index).1))
}

/// Rust comes with one long page about its own libraries.
fn rust_libraries(page: &str) -> Result<Vec<Library>> {
    INSIDE_RUST
        .iter()
        .map(|name| {
            // Some are there in several versions, with the same license. The last one is the newest.
            let section = page
                .split("<h3>")
                .filter(|section| {
                    let title = section.split("</h3>").next().unwrap_or("");
                    title.trim_start_matches("📦 ").rsplit_once('-').is_some_and(|(found, _)| found == *name)
                })
                .last()
                .ok_or(format!("{name}: not in Rust's list"))?;
            let text = section
                .split("<summary><code>")
                .find(|part| part.starts_with("LICENSE-MIT"))
                .or_else(|| section.split("<summary><code>").find(|part| part.starts_with("LICENSE")))
                .and_then(|part| part.split_once("<pre>")?.1.split_once("</pre>"))
                .ok_or(format!("{name}: no license in Rust's list"))?
                .0;
            let text = text
                .replace("&#34;", "\"")
                .replace("&#39;", "'")
                .replace("&lt;", "<")
                .replace("&gt;", ">")
                .replace("&amp;", "&");
            Ok(Library { name: inside_rust(name), text })
        })
        .collect()
}

fn inside_rust(name: &str) -> String {
    format!("{name}, in the Rust Standard Library")
}

fn group(title: &str, text: &str) -> Value {
    let mut group = Dictionary::new();
    group.insert("Type".into(), "PSGroupSpecifier".into());
    group.insert("Title".into(), title.into());
    group.insert("FooterText".into(), text.trim().into());
    group.into()
}

fn run(program: &str, arguments: &[&str]) -> Result<String> {
    let output = Command::new(program).args(arguments).output()?;
    if !output.status.success() {
        return Err(format!("{program}: {}", String::from_utf8_lossy(&output.stderr)).into());
    }
    Ok(String::from_utf8(output.stdout)?)
}
