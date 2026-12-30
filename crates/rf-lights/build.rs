// The icon and the version resource of trafficlights.exe: without them Windows shows a blank program on the desktop and in Start.
fn main() {
    println!("cargo:rerun-if-changed=assets/trafficlights.ico");
    #[cfg(windows)]
    resources();
}

#[cfg(windows)]
fn resources() {
    let out = std::path::PathBuf::from(std::env::var("OUT_DIR").unwrap());
    let ver = std::env::var("CARGO_PKG_VERSION").unwrap();
    let n: Vec<u32> = ver.split(['.', '-', '+']).take(3).map(|p| p.parse().unwrap_or(0)).collect();
    let commas = format!("{},{},{},0", n.first().unwrap_or(&0), n.get(1).unwrap_or(&0), n.get(2).unwrap_or(&0));
    let icon = std::path::Path::new(&std::env::var("CARGO_MANIFEST_DIR").unwrap()).join("assets/trafficlights.ico");
    let icon = icon.display().to_string().replace('\\', "/");
    // (icon 1 is the program's: the desktop shortcut shows it, and the settings window asks for it by that number)
    let rc = format!(
        "1 ICON \"{icon}\"\n1 VERSIONINFO\nFILEVERSION {commas}\nPRODUCTVERSION {commas}\nFILEOS 0x40004\nFILETYPE 0x1\nBEGIN\n  BLOCK \"StringFileInfo\"\n  BEGIN\n    BLOCK \"040904B0\"\n    BEGIN\n      VALUE \"FileDescription\", \"Traffic Lights\"\n      VALUE \"ProductName\", \"Traffic Lights\"\n      VALUE \"FileVersion\", \"{ver}\"\n      VALUE \"ProductVersion\", \"{ver}\"\n      VALUE \"OriginalFilename\", \"trafficlights.exe\"\n      VALUE \"LegalCopyright\", \"MIT License\"\n    END\n  END\n  BLOCK \"VarFileInfo\"\n  BEGIN\n    VALUE \"Translation\", 0x0409, 0x04B0\n  END\nEND\n"
    );
    let path = out.join("trafficlights.rc");
    std::fs::write(&path, rc).expect("write trafficlights.rc");
    embed_resource::compile_for(&path, ["trafficlights"], embed_resource::NONE).manifest_optional().expect("embed the resources");
}
