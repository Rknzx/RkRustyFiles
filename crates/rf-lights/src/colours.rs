//! What the settings window keeps. The three circles' colours (0x00RRGGBB), in the order close, size, hide: the add-on reads them,
//! and so does rustyfiles, which draws the circles in its own windows (`rf-app/src/theme.rs` holds the same names and defaults).
//! And whether the window itself is dark, as it is until the user says otherwise.

const KEY: &str = r"Software\rustyfiles\TrafficLights";
const NAMES: [&str; 3] = ["Close", "Maximise", "Minimise"];
pub const DEFAULT: [u32; 3] = [0x00ff_5f57, 0x0028_c840, 0x00fe_bc2e];

pub fn load() -> [u32; 3] {
    let key = windows_registry::CURRENT_USER.open(KEY).ok();
    std::array::from_fn(|i| key.as_ref().and_then(|k| k.get_u32(NAMES[i]).ok()).map_or(DEFAULT[i], |c| c & 0x00ff_ffff))
}

pub fn save(colours: [u32; 3]) {
    let Ok(key) = windows_registry::CURRENT_USER.create(KEY) else { return };
    for (name, colour) in NAMES.iter().zip(colours) {
        let _ = key.set_u32(name, colour);
    }
}

pub fn dark() -> bool {
    !windows_registry::CURRENT_USER.open(KEY).and_then(|k| k.get_u32("Dark")).is_ok_and(|v| v == 0)
}

pub fn set_dark(dark: bool) {
    if let Ok(key) = windows_registry::CURRENT_USER.create(KEY) {
        let _ = key.set_u32("Dark", u32::from(dark));
    }
}

/// Back to as before the add-on was installed.
pub fn forget() {
    let _ = windows_registry::CURRENT_USER.remove_tree(KEY);
}

/// The colour of a circle under the pointer.
pub fn darker(rgb: u32) -> u32 {
    let part = |shift: u32| ((rgb >> shift & 0xff) * 78 / 100) << shift;
    part(16) | part(8) | part(0)
}
