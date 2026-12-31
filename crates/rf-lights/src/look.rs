//! What the settings window keeps of the circles: their colours (0x00RRGGBB), signs and heights, in the order close, maximise,
//! minimise, how wide they are and the gap between them. The add-on reads it, and so does rustyfiles, which draws the circles in its own windows.
//! And whether the settings window itself is dark, as it is until the user says otherwise.

use crate::sign::Sign;

#[cfg(windows)]
const KEY: &str = r"Software\rustyfiles\TrafficLights";
#[cfg(windows)]
const COLOURS: [&str; 3] = ["Close", "Maximise", "Minimise"];
#[cfg(windows)]
const SIGNS: [&str; 3] = ["CloseSign", "MaximiseSign", "MinimiseSign"];
#[cfg(windows)]
const LIFTS: [&str; 3] = ["CloseLift", "MaximiseLift", "MinimiseLift"];

/// The widths a circle can be given (px at 100 %), and how far one press of the settings window moves it.
pub const LEAST_SIZE: u32 = 8;
pub const MOST_SIZE: u32 = 20;
pub const SIZE_STEP: u32 = 2;
/// The gaps between two circles that can be chosen (px at 100 %), and how far one press of the settings window moves it.
pub const LEAST_GAP: u32 = 2;
pub const MOST_GAP: u32 = 24;
pub const GAP_STEP: u32 = 2;
/// The farthest a circle can be put above or below the title bar's middle (px at 100 %).
pub const MOST_LIFT: i32 = 8;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Look {
    pub colours: [u32; 3],
    pub signs: [Sign; 3],
    /// Each circle's width (px at 100 %).
    pub size: u32,
    /// From one circle's edge to the next one's (px at 100 %).
    pub gap: u32,
    /// Each circle's height: this far above the title bar's middle, below it when negative (px at 100 %).
    pub lift: [i32; 3],
}

pub const DEFAULT: Look = Look { colours: [0x00ff_5f57, 0x0028_c840, 0x00fe_bc2e], signs: [Sign::Cross, Sign::Plus, Sign::Minus], size: 12, gap: 8, lift: [0; 3] };

impl Look {
    /// From one circle's middle to the next one's (px at 100 %).
    pub fn step(&self) -> i32 {
        (self.size + self.gap) as i32
    }
}

/// The look as stored; whatever is not there, or makes no sense, is as it comes.
pub fn load() -> Look {
    #[cfg(windows)]
    {
        let Ok(key) = windows_registry::CURRENT_USER.open(KEY) else { return DEFAULT };
        Look {
            colours: std::array::from_fn(|i| key.get_u32(COLOURS[i]).map_or(DEFAULT.colours[i], |c| c & 0x00ff_ffff)),
            signs: std::array::from_fn(|i| key.get_u32(SIGNS[i]).ok().and_then(Sign::from_number).unwrap_or(DEFAULT.signs[i])),
            size: key.get_u32("Size").map_or(DEFAULT.size, |v| v.clamp(LEAST_SIZE, MOST_SIZE)),
            gap: key.get_u32("Gap").map_or(DEFAULT.gap, |g| g.clamp(LEAST_GAP, MOST_GAP)),
            // (a height below the middle is stored as the same bits)
            lift: std::array::from_fn(|i| key.get_u32(LIFTS[i]).map_or(0, |v| (v as i32).clamp(-MOST_LIFT, MOST_LIFT))),
        }
    }
    #[cfg(not(windows))]
    DEFAULT
}

#[cfg(windows)]
pub fn save(look: Look) {
    let Ok(key) = windows_registry::CURRENT_USER.create(KEY) else { return };
    for i in 0..3 {
        let _ = key.set_u32(COLOURS[i], look.colours[i]);
        let _ = key.set_u32(SIGNS[i], look.signs[i].number());
        let _ = key.set_u32(LIFTS[i], look.lift[i] as u32);
    }
    let _ = key.set_u32("Size", look.size);
    let _ = key.set_u32("Gap", look.gap);
}

#[cfg(windows)]
pub fn dark() -> bool {
    !windows_registry::CURRENT_USER.open(KEY).and_then(|k| k.get_u32("Dark")).is_ok_and(|v| v == 0)
}

#[cfg(windows)]
pub fn set_dark(dark: bool) {
    if let Ok(key) = windows_registry::CURRENT_USER.create(KEY) {
        let _ = key.set_u32("Dark", u32::from(dark));
    }
}

/// Back to as before the add-on was installed.
#[cfg(windows)]
pub fn forget() {
    let _ = windows_registry::CURRENT_USER.remove_tree(KEY);
}

/// The title bar's colour row by row, from `wide` samples of each row beside the cover. A row that shows the bar's own colour
/// anywhere is that colour: a title's letters leave some of it between them, and identical dots, smoothed to identical
/// colours, could outnumber it. A row that shows none of it (a line along the window's top, or under the bar) is what most of
/// its samples are.
pub fn bar_rows(samples: &[u32], wide: usize) -> Vec<u32> {
    let bar = commonest(samples);
    samples.chunks(wide.max(1)).map(|row| if row.contains(&bar) { bar } else { commonest(row) }).collect()
}

/// The colour most of the samples have, the first of them where several are as common.
fn commonest(samples: &[u32]) -> u32 {
    let mut best = (0, samples.first().copied().unwrap_or(0));
    for &colour in samples {
        let as_it = samples.iter().filter(|&&other| other == colour).count();
        if as_it > best.0 {
            best = (as_it, colour);
        }
    }
    best.1
}

/// A circle the window has no use for, on a title bar of this colour.
pub fn grey(bar: u32) -> u32 {
    if light(bar) { 0x00cd_cdcd } else { 0x005a_5a5a }
}

/// The colour of the sign on a circle: a deep shade of the circle's own, or white on one that is nearly black.
pub fn ink(circle: u32) -> u32 {
    if light(circle) {
        let part = |shift: u32| ((circle >> shift & 0xff) * 35 / 100) << shift;
        part(16) | part(8) | part(0)
    } else {
        0x00ff_ffff
    }
}

fn light(rgb: u32) -> bool {
    let [r, g, b] = [16, 8, 0].map(|shift| rgb >> shift & 0xff);
    r * 299 + g * 587 + b * 114 > 70_000
}

/// The colour of a circle under the pointer.
pub fn darker(rgb: u32) -> u32 {
    let part = |shift: u32| ((rgb >> shift & 0xff) * 78 / 100) << shift;
    part(16) | part(8) | part(0)
}

#[cfg(test)]
mod tests {
    use super::bar_rows;

    #[test]
    fn a_titles_letters_are_left_out_and_a_line_runs_on() {
        const BAR: u32 = 0xffffff;
        const LINE: u32 = 0x3070d0;
        const DOT: u32 = 0xffffaf;
        #[rustfmt::skip]
        let samples = [
            LINE, LINE, LINE, LINE,
            BAR,  BAR,  BAR,  BAR,
            DOT,  DOT,  BAR,  DOT,
            BAR,  BAR,  BAR,  BAR,
        ];
        assert_eq!(bar_rows(&samples, 4), [LINE, BAR, BAR, BAR]);
    }
}
