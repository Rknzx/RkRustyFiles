//! The add-on's window, which Open shows: a switch for the circles, each one's colour, the sign it shows under the pointer and
//! how high it stands, their size, the gap between them, and dark or light for the window.
//!
//! It draws its whole self, top bar and close button too: a window with Windows' own frame gets a thin line around it, which
//! shows light on black, and Windows 10 has no way to give it another colour.
//!
//! It is a program of its own beside the one that draws the circles (`trafficlights.exe --start`). The switch starts and ends that
//! one; what is chosen is stored (`look.rs`) and the running one is told to read it again.

use std::cell::RefCell;
use std::time::{Duration, Instant};

use windows::Win32::Foundation::*;
use windows::Win32::Graphics::Gdi::*;
use windows::Win32::System::LibraryLoader::GetModuleHandleW;
use windows::Win32::UI::Controls::Dialogs::{CC_ANYCOLOR, CC_FULLOPEN, CC_RGBINIT, CHOOSECOLORW, ChooseColorW};
use windows::Win32::UI::HiDpi::{GetDpiForWindow, SetProcessDpiAwarenessContext, DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2};
use windows::Win32::UI::Input::KeyboardAndMouse::{TME_LEAVE, TRACKMOUSEEVENT, TrackMouseEvent};
use windows::Win32::UI::WindowsAndMessaging::*;
use windows::core::{PCWSTR, w};

use crate::win::{at_sign_in, running, running_version, stop_running, tell_look, wide};
use rf_lights::look::{self, Look};
use rf_lights::sign::Sign;

pub const CLASS: PCWSTR = w!("rustyfiles.TrafficLights.Settings");

// Where everything stands, in px at 100 %. `test/ui-test.ps1` clicks at these places.
const WIDTH: i32 = 420;
const HEIGHT: i32 = 558;
/// The height of the top bar the window is moved by, and the close button at its right end.
const BAR: i32 = 32;
const CLOSE: [i32; 4] = [WIDTH - 46, 0, 46, BAR];
const PREVIEW: [i32; 4] = [20, 36, 380, 48];
const SWITCH: [i32; 4] = [354, 104, 46, 26];
// One block a circle: its colours on one line, the signs it can show on the line under it.
const ROWS_TOP: i32 = 150;
const BLOCK: i32 = 76;
const COLOUR_LINE: i32 = 22;
const SIGN_LINE: i32 = 54;
const SWATCH_LEFT: i32 = 124;
const SWATCH_STEP: i32 = 31;
const SWATCH: i32 = 11;
// The circles' size and the gap between them, side by side: less, how much, more.
const SMALLER: [i32; 4] = [62, 390, 34, 30];
const BIGGER: [i32; 4] = [162, 390, 34, 30];
const CLOSER: [i32; 4] = [266, 390, 34, 30];
const FARTHER: [i32; 4] = [366, 390, 34, 30];
// Each circle's height, side by side: its name, and under it lower, how far, and higher.
const HEIGHT_NAMES: i32 = 436;
const HEIGHTS: i32 = 458;
const HEIGHT_LEFT: i32 = 112;
const HEIGHT_STEP: i32 = 100;
const RESET: [i32; 4] = [20, 508, 150, 34];
const DARK_SWITCH: [i32; 4] = [354, 512, 46, 26];
/// (Windows has no name for it here)
const WM_MOUSELEAVE: u32 = 0x02a3;

/// The colours offered; the last place of a row opens Windows' colour window for any other.
const OFFERED: [u32; 8] = [0xff5f57, 0xff9f0a, 0xfebc2e, 0x28c840, 0x32ade6, 0x0a84ff, 0xbf5af2, 0x8e8e93];
const NAMES: [&str; 3] = ["Close", "Maximise", "Minimise"];

#[derive(Clone, Copy, PartialEq)]
enum Spot {
    Switch,
    Offered(usize, usize),
    Other(usize),
    Sign(usize, usize),
    Smaller,
    Bigger,
    Closer,
    Farther,
    Lower(usize),
    Higher(usize),
    Reset,
    Dark,
    Close,
}

struct Ui {
    on: bool,
    look: Look,
    dark: bool,
    hover: Option<Spot>,
    /// Colours made in Windows' colour window, kept while this window is open.
    custom: [COLORREF; 16],
}

thread_local! {
    static UI: RefCell<Ui> = const { RefCell::new(Ui { on: false, look: look::DEFAULT, dark: false, hover: None, custom: [COLORREF(0x00ff_ffff); 16] }) };
}

/// The other order of the same three bytes, as GDI takes a colour.
fn colorref(rgb: u32) -> COLORREF {
    COLORREF((rgb & 0xff) << 16 | (rgb & 0xff00) | (rgb >> 16 & 0xff))
}

/// The middle of the `i`th colour, and of the `i`th sign, of a circle's block.
fn swatch(row: usize, i: usize) -> (i32, i32) {
    (SWATCH_LEFT + i as i32 * SWATCH_STEP, ROWS_TOP + row as i32 * BLOCK + COLOUR_LINE)
}

fn sign_place(row: usize, i: usize) -> (i32, i32) {
    (SWATCH_LEFT + i as i32 * SWATCH_STEP, ROWS_TOP + row as i32 * BLOCK + SIGN_LINE)
}

/// The two buttons of a circle's height.
fn lower(row: usize) -> [i32; 4] {
    [HEIGHT_LEFT + row as i32 * HEIGHT_STEP, HEIGHTS, 26, 28]
}

fn higher(row: usize) -> [i32; 4] {
    [HEIGHT_LEFT + 62 + row as i32 * HEIGHT_STEP, HEIGHTS, 26, 28]
}

fn within(r: [i32; 4], x: i32, y: i32) -> bool {
    x >= r[0] && x < r[0] + r[2] && y >= r[1] && y < r[1] + r[3]
}

/// What stands at a point (px at 100 %).
fn spot_at(x: i32, y: i32) -> Option<Spot> {
    if within(CLOSE, x, y) {
        return Some(Spot::Close);
    }
    if within(SWITCH, x, y) {
        return Some(Spot::Switch);
    }
    if within(SMALLER, x, y) {
        return Some(Spot::Smaller);
    }
    if within(BIGGER, x, y) {
        return Some(Spot::Bigger);
    }
    if within(CLOSER, x, y) {
        return Some(Spot::Closer);
    }
    if within(FARTHER, x, y) {
        return Some(Spot::Farther);
    }
    if within(RESET, x, y) {
        return Some(Spot::Reset);
    }
    if within(DARK_SWITCH, x, y) {
        return Some(Spot::Dark);
    }
    for row in 0..3 {
        if within(lower(row), x, y) {
            return Some(Spot::Lower(row));
        }
        if within(higher(row), x, y) {
            return Some(Spot::Higher(row));
        }
    }
    let on = |(cx, cy): (i32, i32)| (x - cx).pow(2) + (y - cy).pow(2) <= (SWATCH + 3).pow(2);
    for row in 0..3 {
        for i in 0..=OFFERED.len() {
            if on(swatch(row, i)) {
                return Some(if i < OFFERED.len() { Spot::Offered(row, i) } else { Spot::Other(row) });
            }
        }
        for i in 0..Sign::ALL.len() {
            if on(sign_place(row, i)) {
                return Some(Spot::Sign(row, i));
            }
        }
    }
    None
}

/// The picture being painted: shapes with smooth edges go straight into its pixels, text is drawn by Windows afterwards.
struct Canvas<'a> {
    pixels: &'a mut [u32],
    width: i32,
    height: i32,
    scale: f32,
}

impl Canvas<'_> {
    /// A rectangle (px at 100 %) with corners of `radius`; a circle is one whose radius is half its side.
    fn round(&mut self, left: f32, top: f32, width: f32, height: f32, radius: f32, rgb: u32) {
        let s = self.scale;
        let (l, t, w, h, r) = (left * s, top * s, width * s, height * s, radius * s);
        for y in (t.floor() as i32).max(0)..((t + h).ceil() as i32).min(self.height) {
            for x in (l.floor() as i32).max(0)..((l + w).ceil() as i32).min(self.width) {
                let (px, py) = (x as f32 + 0.5, y as f32 + 0.5);
                // (how far the pixel's middle lies outside the shape)
                let dx = (l + r - px).max(px - (l + w - r)).max(0.0);
                let dy = (t + r - py).max(py - (t + h - r)).max(0.0);
                let cover = (r + 0.5 - (dx * dx + dy * dy).sqrt()).clamp(0.0, 1.0);
                self.blend(x, y, rgb, cover);
            }
        }
    }

    /// `cover` of one pixel, which lies inside the picture, is given the colour.
    fn blend(&mut self, x: i32, y: i32, rgb: u32, cover: f32) {
        let at = (y * self.width + x) as usize;
        let under = self.pixels[at];
        let mix = |shift: u32| {
            let (a, b) = ((under >> shift & 0xff) as f32, (rgb >> shift & 0xff) as f32);
            ((a + (b - a) * cover).round() as u32) << shift
        };
        self.pixels[at] = 0xff00_0000 | mix(16) | mix(8) | mix(0);
    }

    /// A sign on a circle of `radius` (px at 100 %) about x, y, as large for it as on a window's circle, which is 6.
    fn sign(&mut self, x: i32, y: i32, radius: i32, sign: Sign, rgb: u32) {
        let scale = self.scale * radius as f32 / 6.0;
        let (cx, cy) = (x as f32 * self.scale, y as f32 * self.scale);
        let reach = (6.0 * scale).ceil();
        for py in ((cy - reach).floor() as i32).max(0)..((cy + reach).ceil() as i32).min(self.height) {
            for px in ((cx - reach).floor() as i32).max(0)..((cx + reach).ceil() as i32).min(self.width) {
                let cover = sign.coverage(px as f32 + 0.5 - cx, py as f32 + 0.5 - cy, scale);
                if cover > 0.0 {
                    self.blend(px, py, rgb, cover);
                }
            }
        }
    }

    fn circle(&mut self, x: i32, y: i32, radius: i32, rgb: u32) {
        let r = radius as f32;
        self.round(x as f32 - r, y as f32 - r, 2.0 * r, 2.0 * r, r, rgb);
    }

    /// One pixel of the screen along each side.
    fn outline(&mut self, rgb: u32) {
        let (w, h) = (self.width as usize, self.height as usize);
        for (at, pixel) in self.pixels.iter_mut().enumerate() {
            if at < w || at >= w * (h - 1) || at % w == 0 || at % w == w - 1 {
                *pixel = 0xff00_0000 | rgb;
            }
        }
    }

    fn switch(&mut self, at: [i32; 4], on: bool, hovered: bool, dark: bool) {
        let [l, t, w, h] = at;
        let track = match (on, hovered) {
            (true, false) => 0x34c759,
            (true, true) => 0x2fb350,
            (false, false) => if dark { 0x48484a } else { 0xd1d1d6 },
            (false, true) => if dark { 0x545456 } else { 0xc4c4ca },
        };
        self.round(l as f32, t as f32, w as f32, h as f32, h as f32 / 2.0, track);
        self.circle(if on { l + w - h / 2 } else { l + h / 2 }, t + h / 2, h / 2 - 3, 0xffffff);
    }
}

struct Theme {
    back: u32,
    panel: u32,
    line: u32,
    text: u32,
    faint: u32,
    /// The line around the window; none on black, where any line shows.
    edge: Option<u32>,
}

const LIGHT: Theme = Theme { back: 0xffffff, panel: 0xf2f2f4, line: 0xe4e4e8, text: 0x1d1d1f, faint: 0x6e6e73, edge: Some(0xc8c8c8) };
const DARK: Theme = Theme { back: 0x000000, panel: 0x1c1c1e, line: 0x2c2c2e, text: 0xf5f5f7, faint: 0x98989d, edge: None };

fn draw_shapes(c: &mut Canvas, ui: &Ui, theme: &Theme) {
    let hovered = |spot: Spot| ui.hover == Some(spot);
    let look = ui.look;
    // a title bar in miniature, with the three circles as they will look: their size, gap and signs
    let [l, t, w, h] = PREVIEW;
    c.round(l as f32, t as f32, w as f32, h as f32, 10.0, theme.panel);
    for (i, colour) in look.colours.into_iter().enumerate() {
        let (x, y) = (l + w - 18 - i as i32 * look.step(), t + h / 2 - look.lift[i]);
        c.circle(x, y, look.size as i32 / 2, colour);
        c.sign(x, y, look.size as i32 / 2, look.signs[i], look::ink(colour));
    }
    if let Some(edge) = theme.edge {
        c.outline(edge);
    }
    // the close button: the close circle while the circles are on, as on every other window, else Windows' cross
    if ui.on {
        let colour = if hovered(Spot::Close) { look::darker(look.colours[0]) } else { look.colours[0] };
        c.circle(WIDTH - 18, BAR / 2, look.size as i32 / 2, colour);
        if hovered(Spot::Close) {
            c.sign(WIDTH - 18, BAR / 2, look.size as i32 / 2, look.signs[0], look::ink(look.colours[0]));
        }
    } else if hovered(Spot::Close) {
        let [l, t, w, h] = CLOSE;
        c.round(l as f32, t as f32, w as f32, h as f32, 0.0, 0xe81123);
    }
    c.switch(SWITCH, ui.on, hovered(Spot::Switch), ui.dark);
    c.switch(DARK_SWITCH, ui.dark, hovered(Spot::Dark), ui.dark);
    let rule = |c: &mut Canvas, y: f32| c.round(20.0, y, (WIDTH - 40) as f32, 1.0, 0.0, theme.line);
    rule(c, 142.0);
    // (a ring round the one in use)
    let ring = |c: &mut Canvas, x: i32, y: i32| {
        c.circle(x, y, SWATCH + 4, theme.text);
        c.circle(x, y, SWATCH + 2, theme.back);
    };
    for (row, &current) in look.colours.iter().enumerate() {
        let chosen = OFFERED.iter().position(|o| *o == current);
        for i in 0..=OFFERED.len() {
            let (x, y) = swatch(row, i);
            let spot = if i < OFFERED.len() { Spot::Offered(row, i) } else { Spot::Other(row) };
            let (fill, picked) = match OFFERED.get(i) {
                Some(&colour) => (colour, chosen == Some(i)),
                // (a colour of one's own shows in the last place; else that place holds a plus sign)
                None => (if chosen.is_none() { current } else { theme.panel }, chosen.is_none()),
            };
            if picked {
                ring(c, x, y);
            }
            c.circle(x, y, if hovered(spot) { SWATCH + 1 } else { SWATCH }, fill);
            if i == OFFERED.len() && chosen.is_some() {
                c.round(x as f32 - 5.0, y as f32 - 1.0, 10.0, 2.0, 1.0, theme.text);
                c.round(x as f32 - 1.0, y as f32 - 5.0, 2.0, 10.0, 1.0, theme.text);
            }
        }
        for (i, sign) in Sign::ALL.into_iter().enumerate() {
            let (x, y) = sign_place(row, i);
            if look.signs[row] == sign {
                ring(c, x, y);
            }
            c.circle(x, y, if hovered(Spot::Sign(row, i)) { SWATCH + 1 } else { SWATCH }, current);
            c.sign(x, y, SWATCH, sign, look::ink(current));
        }
    }
    rule(c, 380.0);
    // smaller and bigger, closer together and farther apart; faint where there is no further to go
    for (button, spot, at_end, more) in [
        (SMALLER, Spot::Smaller, look.size == look::LEAST_SIZE, false),
        (BIGGER, Spot::Bigger, look.size == look::MOST_SIZE, true),
        (CLOSER, Spot::Closer, look.gap == look::LEAST_GAP, false),
        (FARTHER, Spot::Farther, look.gap == look::MOST_GAP, true),
    ] {
        let [l, t, w, h] = button.map(|v| v as f32);
        c.round(l, t, w, h, 8.0, if hovered(spot) && !at_end { theme.line } else { theme.panel });
        let colour = if at_end { theme.faint } else { theme.text };
        let (x, y) = (l + w / 2.0, t + h / 2.0);
        c.round(x - 6.0, y - 1.0, 12.0, 2.0, 1.0, colour);
        if more {
            c.round(x - 1.0, y - 6.0, 2.0, 12.0, 1.0, colour);
        }
    }
    rule(c, 430.0);
    // each circle's height; faint where there is no further to go
    for (row, &lift) in look.lift.iter().enumerate() {
        for (button, spot, end, up) in [(lower(row), Spot::Lower(row), -look::MOST_LIFT, false), (higher(row), Spot::Higher(row), look::MOST_LIFT, true)] {
            let [l, t, w, h] = button.map(|v| v as f32);
            let at_end = lift == end;
            c.round(l, t, w, h, 8.0, if hovered(spot) && !at_end { theme.line } else { theme.panel });
            let colour = if at_end { theme.faint } else { theme.text };
            // (an arrow head, up or down, a row of the screen at a time)
            let (x, y) = (l + w / 2.0, t + h / 2.0);
            for i in 0..6 {
                let half = i as f32 + 0.5;
                let row_y = if up { y - 3.0 + i as f32 } else { y + 2.0 - i as f32 };
                c.round(x - half, row_y, 2.0 * half, 1.0, 0.0, colour);
            }
        }
    }
    rule(c, 496.0);
    let [l, t, w, h] = RESET;
    let fill = if hovered(Spot::Reset) { theme.line } else { theme.panel };
    c.round(l as f32, t as f32, w as f32, h as f32, 8.0, fill);
}

fn draw_text(dc: HDC, ui: &Ui, theme: &Theme, scale: f32) {
    let px = |v: i32| (v as f32 * scale).round() as i32;
    let font = |size: i32, weight: u32| {
        // SAFETY: a font by name; it is deleted below
        unsafe { CreateFontW(-px(size), 0, 0, 0, weight as i32, 0, 0, 0, DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY, 0, w!("Segoe UI")) }
    };
    let (large, bold, plain, small) = (font(17, FW_SEMIBOLD.0), font(14, FW_SEMIBOLD.0), font(14, FW_NORMAL.0), font(12, FW_NORMAL.0));
    // SAFETY: as above; the font Windows draws its own title bar buttons with
    let glyphs = unsafe { CreateFontW(-px(10), 0, 0, 0, FW_NORMAL.0 as i32, 0, 0, 0, DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY, 0, w!("Segoe MDL2 Assets")) };
    let write = |text: &str, font: HFONT, colour: u32, r: [i32; 4], how: DRAW_TEXT_FORMAT| {
        let mut t: Vec<u16> = text.encode_utf16().collect();
        let mut rect = RECT { left: px(r[0]), top: px(r[1]), right: px(r[0] + r[2]), bottom: px(r[1] + r[3]) };
        // SAFETY: the buffer and the rectangle live through the call, on our own memory device context
        unsafe {
            SelectObject(dc, font.into());
            SetTextColor(dc, colorref(colour));
            DrawTextW(dc, &mut t, &mut rect, how | DT_SINGLELINE | DT_VCENTER | DT_NOPREFIX);
        }
    };
    // SAFETY: our own memory device context
    unsafe { SetBkMode(dc, TRANSPARENT) };
    if !ui.on {
        let colour = if ui.hover == Some(Spot::Close) { 0xffffff } else { theme.text };
        write("\u{e8bb}", glyphs, colour, CLOSE, DT_CENTER);
    }
    write("Traffic Lights", large, theme.text, [PREVIEW[0] + 16, PREVIEW[1], 220, PREVIEW[3]], DT_LEFT);
    write(if ui.on { "On" } else { "Off" }, bold, theme.text, [20, 96, 300, 22], DT_LEFT);
    write(if ui.on { "On every window, and again when you sign in." } else { "Windows shows its ordinary buttons." }, small, theme.faint, [20, 118, 320, 20], DT_LEFT);
    for (row, name) in NAMES.iter().enumerate() {
        let top = ROWS_TOP + row as i32 * BLOCK;
        write(name, plain, theme.text, [20, top + COLOUR_LINE - 11, 96, 22], DT_LEFT);
        write("Sign on hover", small, theme.faint, [20, top + SIGN_LINE - 10, 96, 20], DT_LEFT);
    }
    for (name, left, value, less, more) in [("Size", 20, ui.look.size, SMALLER, BIGGER), ("Gap", 218, ui.look.gap, CLOSER, FARTHER)] {
        write(name, plain, theme.text, [left, less[1], 42, less[3]], DT_LEFT);
        write(&format!("{value} px"), plain, theme.text, [less[0] + less[2], less[1], more[0] - less[0] - less[2], less[3]], DT_CENTER);
    }
    write("Height", plain, theme.text, [20, HEIGHTS, 80, 28], DT_LEFT);
    for (row, (name, &lift)) in NAMES.iter().zip(&ui.look.lift).enumerate() {
        let left = lower(row)[0];
        write(name, small, theme.faint, [left, HEIGHT_NAMES, 88, 18], DT_CENTER);
        let far = if lift == 0 { "0".to_string() } else { format!("{lift:+}") };
        write(&far, plain, theme.text, [left + 26, HEIGHTS, 36, 28], DT_CENTER);
    }
    write("Reset to defaults", plain, theme.text, RESET, DT_CENTER);
    write("Dark mode", plain, theme.text, [DARK_SWITCH[0] - 112, RESET[1], 100, RESET[3]], DT_RIGHT);
    for f in [large, bold, plain, small, glyphs] {
        // SAFETY: made above, no longer selected into anything that is used
        let _ = unsafe { DeleteObject(f.into()) };
    }
}

fn paint(h: HWND) {
    let mut ps = PAINTSTRUCT::default();
    let mut client = RECT::default();
    // SAFETY: our own window inside WM_PAINT; a top-down 32 bit bitmap of the client's size, written only inside those bounds,
    // then copied to the window and released with its device context
    unsafe {
        let target = BeginPaint(h, &mut ps);
        let _ = GetClientRect(h, &mut client);
        let (w, hgt) = (client.right, client.bottom);
        let scale = dpi_of(h) as f32 / 96.0;
        let info = BITMAPINFO { bmiHeader: BITMAPINFOHEADER { biSize: size_of::<BITMAPINFOHEADER>() as u32, biWidth: w, biHeight: -hgt, biPlanes: 1, biBitCount: 32, ..Default::default() }, ..Default::default() };
        let dc = CreateCompatibleDC(Some(target));
        let mut bits = std::ptr::null_mut();
        if w > 0
            && hgt > 0
            && let Ok(bitmap) = CreateDIBSection(Some(target), &info, DIB_RGB_COLORS, &mut bits, None, 0)
        {
            let before = SelectObject(dc, bitmap.into());
            UI.with_borrow(|ui| {
                let theme = if ui.dark { &DARK } else { &LIGHT };
                let pixels = std::slice::from_raw_parts_mut(bits.cast::<u32>(), (w * hgt) as usize);
                pixels.fill(0xff00_0000 | theme.back);
                draw_shapes(&mut Canvas { pixels, width: w, height: hgt, scale }, ui, theme);
                draw_text(dc, ui, theme, scale);
            });
            let _ = BitBlt(target, 0, 0, w, hgt, Some(dc), 0, 0, SRCCOPY);
            SelectObject(dc, before);
            let _ = DeleteObject(bitmap.into());
        }
        let _ = DeleteDC(dc);
        let _ = EndPaint(h, &ps);
    }
}

fn repaint(h: HWND) {
    // SAFETY: our own window
    let _ = unsafe { InvalidateRect(Some(h), None, false) };
}

/// Starts the program that draws the circles, and waits until it is there.
fn start() {
    let Ok(exe) = std::env::current_exe() else { return };
    if let Err(e) = std::process::Command::new(exe).arg("--start").spawn() {
        crate::win::say(&format!("Traffic Lights could not start: {e}"));
        return;
    }
    let until = Instant::now() + Duration::from_secs(3);
    while Instant::now() < until && !running() {
        std::thread::sleep(Duration::from_millis(50));
    }
}

fn switch(on: bool) {
    at_sign_in(on);
    if on {
        start();
    } else {
        stop_running();
    }
}

fn set_look(h: HWND, look: Look) {
    UI.with_borrow_mut(|ui| ui.look = look);
    look::save(look);
    tell_look();
    repaint(h);
}

/// Windows' own colour window, for a colour that is not offered. `None` when it was closed without one.
fn any_colour(h: HWND, now: u32) -> Option<u32> {
    let mut custom = UI.with_borrow(|ui| ui.custom);
    let mut choose = CHOOSECOLORW { lStructSize: size_of::<CHOOSECOLORW>() as u32, hwndOwner: h, rgbResult: colorref(now), lpCustColors: custom.as_mut_ptr(), Flags: CC_RGBINIT | CC_FULLOPEN | CC_ANYCOLOR, ..Default::default() };
    // SAFETY: `choose` states its size and points at sixteen colours that live through the call
    let chosen = unsafe { ChooseColorW(&mut choose) }.as_bool();
    UI.with_borrow_mut(|ui| ui.custom = custom);
    // (the same swap turns GDI's order back into ours)
    chosen.then(|| colorref(choose.rgbResult.0).0)
}

fn clicked(h: HWND, spot: Spot) {
    let (on, mut look) = UI.with_borrow(|ui| (ui.on, ui.look));
    match spot {
        Spot::Switch => {
            switch(!on);
            UI.with_borrow_mut(|ui| ui.on = running());
            repaint(h);
        }
        Spot::Offered(row, i) => {
            look.colours[row] = OFFERED[i];
            set_look(h, look);
        }
        Spot::Other(row) => {
            if let Some(colour) = any_colour(h, look.colours[row]) {
                look.colours[row] = colour;
                set_look(h, look);
            }
        }
        Spot::Sign(row, i) => {
            look.signs[row] = Sign::ALL[i];
            set_look(h, look);
        }
        Spot::Smaller | Spot::Bigger => {
            look.size = if spot == Spot::Smaller { look.size.saturating_sub(look::SIZE_STEP) } else { look.size + look::SIZE_STEP }.clamp(look::LEAST_SIZE, look::MOST_SIZE);
            set_look(h, look);
        }
        Spot::Closer | Spot::Farther => {
            look.gap = if spot == Spot::Closer { look.gap.saturating_sub(look::GAP_STEP) } else { look.gap + look::GAP_STEP }.clamp(look::LEAST_GAP, look::MOST_GAP);
            set_look(h, look);
        }
        Spot::Lower(row) | Spot::Higher(row) => {
            let step = if spot == Spot::Higher(row) { 1 } else { -1 };
            look.lift[row] = (look.lift[row] + step).clamp(-look::MOST_LIFT, look::MOST_LIFT);
            set_look(h, look);
        }
        Spot::Reset => set_look(h, look::DEFAULT),
        Spot::Dark => {
            let dark = !UI.with_borrow(|ui| ui.dark);
            UI.with_borrow_mut(|ui| ui.dark = dark);
            look::set_dark(dark);
            repaint(h);
        }
        Spot::Close => {
            // SAFETY: our own window
            let _ = unsafe { DestroyWindow(h) };
        }
    }
}

fn hover(h: HWND, spot: Option<Spot>) {
    if UI.with_borrow(|ui| ui.hover) != spot {
        UI.with_borrow_mut(|ui| ui.hover = spot);
        repaint(h);
    }
}

/// The dots per inch the window is drawn at: its screen's, or fewer where it would then be taller than the screen has room
/// for (768 rows at 150 %), so that all of it can be reached.
fn dpi_of(h: HWND) -> i32 {
    let mut monitor = MONITORINFO { cbSize: size_of::<MONITORINFO>() as u32, ..Default::default() };
    // SAFETY: plain reads; `monitor` states its own size
    let (own, read) = unsafe { (GetDpiForWindow(h).max(96) as i32, GetMonitorInfoW(MonitorFromWindow(h, MONITOR_DEFAULTTONEAREST), &mut monitor).as_bool()) };
    if read { own.min((monitor.rcWork.bottom - monitor.rcWork.top) * 96 / HEIGHT) } else { own }
}

/// The point of a mouse message in px at 100 %.
fn point(h: HWND, l: LPARAM) -> (i32, i32) {
    let dpi = dpi_of(h);
    ((l.0 as i16 as i32) * 96 / dpi, ((l.0 >> 16) as i16 as i32) * 96 / dpi)
}

unsafe extern "system" fn window_proc(h: HWND, m: u32, w: WPARAM, l: LPARAM) -> LRESULT {
    // SAFETY: our own window on this thread
    unsafe {
        match m {
            WM_PAINT => paint(h),
            WM_ERASEBKGND => return LRESULT(1),
            // the top bar, apart from the close button, is what the window is moved by
            WM_NCHITTEST => {
                let mut p = POINT { x: l.0 as i16 as i32, y: (l.0 >> 16) as i16 as i32 };
                let _ = ScreenToClient(h, &mut p);
                let dpi = dpi_of(h);
                let (x, y) = (p.x * 96 / dpi, p.y * 96 / dpi);
                return LRESULT(if (0..BAR).contains(&y) && !within(CLOSE, x, y) { HTCAPTION } else { HTCLIENT } as isize);
            }
            WM_MOUSEMOVE => {
                let (x, y) = point(h, l);
                hover(h, spot_at(x, y));
                // (asks to be told when the pointer goes)
                let mut leave = TRACKMOUSEEVENT { cbSize: size_of::<TRACKMOUSEEVENT>() as u32, dwFlags: TME_LEAVE, hwndTrack: h, dwHoverTime: 0 };
                let _ = TrackMouseEvent(&mut leave);
            }
            WM_MOUSELEAVE => hover(h, None),
            WM_SETCURSOR if l.0 as u16 as u32 == HTCLIENT => {
                let over = UI.with_borrow(|ui| ui.hover).is_some();
                SetCursor(LoadCursorW(None, if over { IDC_HAND } else { IDC_ARROW }).ok());
                return LRESULT(1);
            }
            WM_LBUTTONUP => {
                let (x, y) = point(h, l);
                if let Some(spot) = spot_at(x, y) {
                    clicked(h, spot);
                }
            }
            // (Esc)
            WM_KEYDOWN if w.0 == 0x1b => {
                let _ = DestroyWindow(h);
            }
            // (the circles can be ended from elsewhere: the switch follows)
            WM_TIMER => {
                let on = running();
                if UI.with_borrow(|ui| ui.on) != on {
                    UI.with_borrow_mut(|ui| ui.on = on);
                    repaint(h);
                }
            }
            WM_DPICHANGED => {
                let r = *(l.0 as *const RECT);
                let dpi = dpi_of(h);
                let _ = SetWindowPos(h, None, r.left, r.top, WIDTH * dpi / 96, HEIGHT * dpi / 96, SWP_NOZORDER | SWP_NOACTIVATE);
                repaint(h);
            }
            WM_DESTROY => PostQuitMessage(0),
            _ => return DefWindowProcW(h, m, w, l),
        }
    }
    LRESULT(0)
}

/// Shows the window and serves it until it is closed. Opened while it is already there, that one comes forward.
pub fn show() {
    // SAFETY: standard set-up of one window and its message loop, all on this thread
    unsafe {
        let _ = SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
        if let Ok(there) = FindWindowW(CLASS, None) {
            let _ = ShowWindow(there, SW_RESTORE);
            let _ = SetForegroundWindow(there);
            return;
        }
        // (a copy from before an update still draws the circles: this version takes its place)
        if running() && running_version().as_deref() != Some(env!("CARGO_PKG_VERSION")) && stop_running() {
            at_sign_in(true);
            start();
        }
        let dark = look::dark();
        UI.with_borrow_mut(|ui| (ui.on, ui.look, ui.dark) = (running(), look::load(), dark));
        let Ok(module) = GetModuleHandleW(None) else { return };
        // (the program's own icon, number 1 in its resources: on the taskbar and Alt+Tab)
        let icon = LoadIconW(Some(module.into()), PCWSTR(std::ptr::without_provenance(1))).unwrap_or_default();
        let class = WNDCLASSEXW { cbSize: size_of::<WNDCLASSEXW>() as u32, style: CS_DROPSHADOW, lpfnWndProc: Some(window_proc), hInstance: module.into(), lpszClassName: CLASS, hIcon: icon, hIconSm: icon, ..Default::default() };
        RegisterClassExW(&class);
        // (no frame of Windows' own; it still has a place on the taskbar, and can be minimised and closed from there)
        let style = WS_POPUP | WS_SYSMENU | WS_MINIMIZEBOX;
        let title = wide("Traffic Lights");
        let Ok(window) = CreateWindowExW(WINDOW_EX_STYLE(0), CLASS, PCWSTR(title.as_ptr()), style, 0, 0, WIDTH, HEIGHT, None, None, Some(module.into()), None) else { return };
        // in the middle of the screen the pointer is on, in that screen's scale
        let mut pointer = POINT::default();
        let _ = GetCursorPos(&mut pointer);
        let mut monitor = MONITORINFO { cbSize: size_of::<MONITORINFO>() as u32, ..Default::default() };
        let _ = GetMonitorInfoW(MonitorFromPoint(pointer, MONITOR_DEFAULTTOPRIMARY), &mut monitor);
        let work = monitor.rcWork;
        let _ = SetWindowPos(window, None, work.left, work.top, 0, 0, SWP_NOSIZE | SWP_NOZORDER);
        let dpi = dpi_of(window);
        let (wide_, tall) = (WIDTH * dpi / 96, HEIGHT * dpi / 96);
        let _ = SetWindowPos(window, None, (work.left + work.right - wide_) / 2, (work.top + work.bottom - tall) / 2, wide_, tall, SWP_NOZORDER);
        SetTimer(Some(window), 1, 500, None);
        let _ = ShowWindow(window, SW_SHOWNORMAL);
        let _ = SetForegroundWindow(window);
        let mut msg = MSG::default();
        while GetMessageW(&mut msg, None, 0, 0).as_bool() {
            let _ = TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }
    }
}
