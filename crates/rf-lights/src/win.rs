use std::cell::RefCell;
use std::collections::HashMap;
use std::time::{Duration, Instant};

use windows::Win32::Foundation::*;
use windows::Win32::Graphics::Dwm::{DWMWA_CAPTION_BUTTON_BOUNDS, DWMWA_CLOAKED, DWMWA_EXTENDED_FRAME_BOUNDS, DwmGetWindowAttribute};
use windows::Win32::Graphics::Gdi::*;
use windows::Win32::System::LibraryLoader::GetModuleHandleW;
use windows::Win32::System::Threading::{CreateMutexW, OpenProcess, PROCESS_NAME_WIN32, PROCESS_QUERY_LIMITED_INFORMATION, QueryFullProcessImageNameW};
use windows::Win32::UI::HiDpi::{DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2, GetDpiForWindow, SetProcessDpiAwarenessContext};
use windows::Win32::UI::WindowsAndMessaging::*;
use windows::core::{BOOL, PCWSTR, w};

const CONTROL: PCWSTR = w!("rustyfiles.TrafficLights");
const LIGHTS: PCWSTR = w!("rustyfiles.TrafficLight");
const RUN_KEY: &str = r"Software\Microsoft\Windows\CurrentVersion\Run";
const RUN_NAME: &str = "rustyfiles Traffic Lights";

/// How often the windows are looked at.
const EVERY_MS: u32 = 30;
/// How often a window is asked for its buttons again, and its title bar's colour looked at, with nothing changed.
const ASK_AGAIN: Duration = Duration::from_millis(1500);

#[derive(Clone, Copy, PartialEq, Eq)]
enum Kind {
    Close,
    Maximise,
    Minimise,
}

/// One button, from the visible window's top left corner (device px).
#[derive(Clone, Copy, PartialEq)]
struct Button {
    kind: Kind,
    left: i32,
    right: i32,
    height: i32,
}

/// A circle as drawn: where its middle is in the overlay (device px).
#[derive(Clone, Copy)]
struct Spot {
    kind: Kind,
    x: i32,
    y: i32,
    /// How far from its middle it takes the pointer: the circle itself.
    reach: i32,
}

struct Lights {
    overlay: HWND,
    spots: Vec<Spot>,
    /// The circle the left button went down on.
    pressed: Option<Kind>,
    buttons: Vec<Button>,
    asked: Instant,
    size: (i32, i32),
    /// The title bar's colour beside the buttons (0x00BBGGRR), so that the program's own marks are covered.
    back: u32,
    drawn: Option<(RECT, u32, Option<usize>)>,
    seen: bool,
}

thread_local! {
    static ALL: RefCell<HashMap<isize, Lights>> = RefCell::new(HashMap::new());
}

fn wide(s: &str) -> Vec<u16> {
    s.encode_utf16().chain(Some(0)).collect()
}

fn say(text: &str) {
    let t = wide(text);
    // SAFETY: both strings are NUL-terminated and outlive the call
    unsafe { MessageBoxW(None, PCWSTR(t.as_ptr()), w!("Traffic Lights"), MB_OK | MB_ICONINFORMATION | MB_SETFOREGROUND) };
}

/// The path the sign-in entry names: the one that stays the same across updates of the add-on, where there is one.
fn own_path() -> Option<std::path::PathBuf> {
    let me = std::env::current_exe().ok()?;
    let steady = me.parent()?.parent()?.join("current").join(me.file_name()?);
    Some(if steady.is_file() { steady } else { me })
}

fn at_sign_in(on: bool) {
    let Ok(key) = windows_registry::CURRENT_USER.create(RUN_KEY) else { return };
    if on {
        if let Some(path) = own_path() {
            let _ = key.set_string(RUN_NAME, format!("\"{}\" --start", path.display()));
        }
    } else {
        let _ = key.remove_value(RUN_NAME);
    }
}

/// Asks a running copy to end. False when there is none.
fn stop_running() -> bool {
    // SAFETY: plain window calls; a window that went meanwhile makes them fail harmlessly
    unsafe {
        let Ok(other) = FindWindowW(CONTROL, None) else { return false };
        PostMessageW(Some(other), WM_CLOSE, WPARAM(0), LPARAM(0)).is_ok()
    }
}

pub fn run() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let has = |a: &str| args.iter().any(|x| x == a);
    if has("--uninstall") {
        at_sign_in(false);
        stop_running();
        return;
    }
    // SAFETY: standard set-up of a hidden control window and its message loop, all on this thread
    unsafe {
        let _ = SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
        let _one = CreateMutexW(None, false, w!("Local\\RustyfilesTrafficLights"));
        if GetLastError() == ERROR_ALREADY_EXISTS {
            // (at sign-in a second copy just leaves; opened by hand, it is the off switch)
            if !has("--start") && stop_running() {
                at_sign_in(false);
                say("Traffic Lights are off. Open the add-on again to turn them on.");
            }
            return;
        }
        let Ok(module) = GetModuleHandleW(None) else { return };
        for (name, procedure) in [(CONTROL, control_proc as unsafe extern "system" fn(HWND, u32, WPARAM, LPARAM) -> LRESULT), (LIGHTS, light_proc)] {
            let class = WNDCLASSEXW { cbSize: size_of::<WNDCLASSEXW>() as u32, lpfnWndProc: Some(procedure), hInstance: module.into(), lpszClassName: name, hCursor: LoadCursorW(None, IDC_ARROW).unwrap_or_default(), ..Default::default() };
            RegisterClassExW(&class);
        }
        let Ok(control) = CreateWindowExW(WS_EX_TOOLWINDOW, CONTROL, w!(""), WS_POPUP, 0, 0, 0, 0, None, None, Some(module.into()), None) else { return };
        SetTimer(Some(control), 1, EVERY_MS, None);
        if !has("--start") {
            at_sign_in(true);
            say("Traffic Lights are on, and will start when you sign in. Open the add-on again to turn them off.");
        }
        let mut msg = MSG::default();
        while GetMessageW(&mut msg, None, 0, 0).as_bool() {
            DispatchMessageW(&msg);
        }
    }
}

unsafe extern "system" fn light_proc(h: HWND, m: u32, w: WPARAM, l: LPARAM) -> LRESULT {
    match m {
        // (the window the circles stand on keeps the keyboard)
        WM_MOUSEACTIVATE => LRESULT(MA_NOACTIVATE as isize),
        WM_LBUTTONDOWN | WM_LBUTTONUP => {
            let (x, y) = (l.0 as i16 as i32, (l.0 >> 16) as i16 as i32);
            let done = ALL.with(|all| {
                let mut all = all.try_borrow_mut().ok()?;
                let (&target, lights) = all.iter_mut().find(|(_, lights)| lights.overlay == h)?;
                let under = spot_at(&lights.spots, x, y).map(|i| lights.spots[i].kind);
                if m == WM_LBUTTONDOWN {
                    lights.pressed = under;
                    return None;
                }
                // (only a press and a release on the same circle count)
                let pressed = lights.pressed.take();
                under.filter(|k| Some(*k) == pressed).map(|k| (HWND(target as *mut _), k))
            });
            if let Some((target, kind)) = done {
                act(target, kind);
            }
            LRESULT(0)
        }
        // SAFETY: the default handling of our own window's message
        _ => unsafe { DefWindowProcW(h, m, w, l) },
    }
}

unsafe extern "system" fn control_proc(h: HWND, m: u32, wp: WPARAM, lp: LPARAM) -> LRESULT {
    // SAFETY: our own window on this thread
    unsafe {
        match m {
            WM_TIMER => {
                look();
                LRESULT(0)
            }
            WM_DESTROY => {
                PostQuitMessage(0);
                LRESULT(0)
            }
            _ => DefWindowProcW(h, m, wp, lp),
        }
    }
}

unsafe extern "system" fn collect(h: HWND, found: LPARAM) -> BOOL {
    // SAFETY: `found` is the vector `look` passes, alive for the whole enumeration
    unsafe { (*(found.0 as *mut Vec<HWND>)).push(h) };
    true.into()
}

fn frame_of(h: HWND) -> Option<RECT> {
    let mut r = RECT::default();
    // SAFETY: `r` has the size the call is told
    unsafe { DwmGetWindowAttribute(h, DWMWA_EXTENDED_FRAME_BOUNDS, (&raw mut r).cast(), size_of::<RECT>() as u32) }.ok()?;
    Some(r)
}

/// Whether the window is one that may have buttons: on show, and a program's window rather than a menu, a tip or the desktop.
fn may_have_buttons(h: HWND) -> bool {
    // SAFETY: plain reads of a window's state
    unsafe {
        if !IsWindowVisible(h).as_bool() || IsIconic(h).as_bool() {
            return false;
        }
        let style = GetWindowLongW(h, GWL_STYLE) as u32;
        let ex = GetWindowLongW(h, GWL_EXSTYLE) as u32;
        if style & WS_CHILD.0 != 0 || ex & (WS_EX_TOOLWINDOW.0 | WS_EX_NOACTIVATE.0) != 0 {
            return false;
        }
        let mut cloaked = 0u32;
        let _ = DwmGetWindowAttribute(h, DWMWA_CLOAKED, (&raw mut cloaked).cast(), 4);
        cloaked == 0
    }
}

/// What the window says is at a screen point; `None` when it does not answer (hung, or run as administrator).
fn hit(h: HWND, x: i32, y: i32) -> Option<u32> {
    let at = LPARAM(((y as u16 as u32) << 16 | x as u16 as u32) as isize);
    let mut answer = 0usize;
    // SAFETY: a message with no pointers, given up after 30 ms
    let sent = unsafe { SendMessageTimeoutW(h, WM_NCHITTEST, WPARAM(0), at, SMTO_ABORTIFHUNG | SMTO_BLOCK, 30, Some(&mut answer)) };
    (sent.0 != 0).then_some(answer as u32)
}

fn kind_of(hit: u32) -> Option<Kind> {
    match hit {
        HTCLOSE => Some(Kind::Close),
        HTMAXBUTTON => Some(Kind::Maximise),
        HTMINBUTTON => Some(Kind::Minimise),
        _ => None,
    }
}

/// Whether Windows draws the window's title bar: the program's own area starts below it.
fn standard_title_bar(h: HWND, frame: RECT) -> bool {
    let mut top = POINT::default();
    // SAFETY: plain reads
    let (read, dpi) = unsafe { (ClientToScreen(h, &mut top).as_bool(), GetDpiForWindow(h).max(96) as i32) };
    read && top.y - frame.top >= 24 * dpi / 96
}

/// Whether the window is one of rustyfiles' own.
fn is_rustyfiles(h: HWND) -> bool {
    let mut id = 0u32;
    let mut name = [0u16; 512];
    let mut len = name.len() as u32;
    // SAFETY: the buffer has the length the call is told; the handle is closed again
    let read = unsafe {
        GetWindowThreadProcessId(h, Some(&mut id));
        let Ok(process) = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, id) else { return false };
        let read = QueryFullProcessImageNameW(process, PROCESS_NAME_WIN32, windows::core::PWSTR(name.as_mut_ptr()), &mut len).is_ok();
        let _ = CloseHandle(process);
        read
    };
    read && String::from_utf16_lossy(&name[..len as usize]).to_lowercase().ends_with("\\rustyfiles.exe")
}

/// Whether rustyfiles' interface runs from the right, read from the `look.json` it keeps in the add-ons folder (two folders above
/// the add-on's own version folder).
fn rustyfiles_from_right() -> bool {
    let Some(folder) = std::env::current_exe().ok().and_then(|p| Some(p.parent()?.parent()?.parent()?.to_path_buf())) else { return false };
    let Ok(look) = std::fs::read_to_string(folder.join("look.json")) else { return false };
    let Some(after) = look.split_once("\"language\"").map(|(_, a)| a) else { return false };
    let Some(language) = after.split('"').nth(1) else { return false };
    ["he", "ar", "fa", "ur"].iter().any(|l| language == *l || language.starts_with(&format!("{l}-")))
}

/// rustyfiles' own buttons. Its windows answer `WM_NCHITTEST` for where the pointer last was, not for the point asked, so they are
/// not asked: the buttons are 34 wide, at the right end, or the left one in a right-to-left language, the close button outermost.
fn rustyfiles_buttons(h: HWND, frame: RECT) -> Vec<Button> {
    // SAFETY: plain reads of a window's state
    let (style, dpi) = unsafe { (GetWindowLongW(h, GWL_STYLE) as u32, GetDpiForWindow(h).max(96) as i32) };
    if style & WS_CAPTION.0 != WS_CAPTION.0 || style & WS_SYSMENU.0 == 0 {
        return Vec::new();
    }
    let px = |v: i32| v * dpi / 96;
    let kinds: &[Kind] = if style & (WS_MINIMIZEBOX.0 | WS_MAXIMIZEBOX.0) == 0 { &[Kind::Close] } else { &[Kind::Close, Kind::Maximise, Kind::Minimise] };
    let at_left = rustyfiles_from_right();
    kinds
        .iter()
        .enumerate()
        .map(|(i, &kind)| {
            let inner = i as i32 * px(34);
            let left = if at_left { inner } else { frame.right - frame.left - inner - px(34) };
            // (a little past the innermost one: its edge was left showing by a pixel or two)
            let past = if i + 1 == kinds.len() { px(4) } else { 0 };
            let (left, right) = if at_left { (left, left + px(34) + past) } else { (left - past, left + px(34)) };
            Button { kind, left, right, height: px(32) }
        })
        .collect()
}

/// The window's buttons as it tells them: looked for from the corner they usually stand in, then from the other one. A program in
/// a right-to-left language may put them on the left without marking its window as such (Chrome does).
fn ask_buttons(h: HWND, frame: RECT) -> Vec<Button> {
    // SAFETY: a plain read
    let from_left = unsafe { GetWindowLongW(h, GWL_EXSTYLE) } as u32 & WS_EX_LAYOUTRTL.0 != 0;
    let found = ask_from(h, frame, from_left);
    if found.is_empty() { ask_from(h, frame, !from_left) } else { found }
}

/// Walks along the title bar from one corner and notes what the window answers.
fn ask_from(h: HWND, frame: RECT, from_left: bool) -> Vec<Button> {
    // SAFETY: plain reads of a window's state
    let dpi = unsafe { GetDpiForWindow(h) }.max(96) as i32;
    let px = |v: i32| v * dpi / 96;
    let y = frame.top + px(12);
    let step = px(3).max(2);
    let mut found: Vec<Button> = Vec::new();
    let mut silent = 0;
    for i in 0..(px(200).min(frame.right - frame.left) / step) {
        let x = if from_left { frame.left + 2 + i * step } else { frame.right - 3 - i * step };
        let Some(answer) = hit(h, x, y) else {
            silent += 1;
            if silent > 1 {
                return Vec::new();
            }
            continue;
        };
        let Some(kind) = kind_of(answer) else { continue };
        let at = x - frame.left;
        match found.iter_mut().find(|b| b.kind == kind) {
            Some(b) => (b.left, b.right) = (b.left.min(at), b.right.max(at + step)),
            None => found.push(Button { kind, left: at, right: at + step, height: 0 }),
        }
    }
    for b in &mut found {
        let x = frame.left + (b.left + b.right) / 2;
        let mut height = px(24);
        while height < px(48) && hit(h, x, frame.top + height) .and_then(kind_of) == Some(b.kind) {
            height += step;
        }
        b.height = height;
    }
    found
}

/// Where Windows itself says an ordinary title bar's buttons are, for a window that answered nothing.
fn windows_buttons(h: HWND, frame: RECT) -> Vec<Button> {
    let (mut bounds, mut window) = (RECT::default(), RECT::default());
    // SAFETY: plain reads; `bounds` has the size the call is told
    let (style, read) = unsafe {
        (GetWindowLongW(h, GWL_STYLE) as u32, DwmGetWindowAttribute(h, DWMWA_CAPTION_BUTTON_BOUNDS, (&raw mut bounds).cast(), size_of::<RECT>() as u32).is_ok() && GetWindowRect(h, &mut window).is_ok())
    };
    let wide = bounds.right - bounds.left;
    let tall = bounds.bottom - bounds.top;
    if !read || style & WS_CAPTION.0 != WS_CAPTION.0 || style & WS_SYSMENU.0 == 0 || wide <= 0 || tall <= 0 || wide > frame.right - frame.left {
        return Vec::new();
    }
    let left = window.left + bounds.left - frame.left;
    let height = (window.top + bounds.bottom - frame.top).max(tall);
    // SAFETY: a plain read
    let from_left = unsafe { GetWindowLongW(h, GWL_EXSTYLE) } as u32 & WS_EX_LAYOUTRTL.0 != 0;
    let mut kinds = if style & (WS_MINIMIZEBOX.0 | WS_MAXIMIZEBOX.0) == 0 { vec![Kind::Close] } else { vec![Kind::Minimise, Kind::Maximise, Kind::Close] };
    if from_left {
        kinds.reverse();
    }
    let each = wide / kinds.len() as i32;
    kinds.iter().enumerate().map(|(i, &kind)| Button { kind, left: left + i as i32 * each, right: left + (i as i32 + 1) * each, height }).collect()
}

/// The colour on screen just inward of the buttons, when nothing lies over the window there.
fn back_colour(h: HWND, frame: RECT, buttons: &[Button]) -> Option<u32> {
    let (low, high) = (buttons.iter().map(|b| b.left).min()?, buttons.iter().map(|b| b.right).max()?);
    let inward = if low > (frame.right - frame.left) / 2 { low - 6 } else { high + 6 };
    let point = POINT { x: frame.left + inward, y: frame.top + buttons[0].height / 2 };
    // SAFETY: plain calls; the screen's device context is released before returning
    unsafe {
        if GetAncestor(WindowFromPoint(point), GA_ROOT) != h {
            return None;
        }
        let screen = GetDC(None);
        let colour = GetPixel(screen, point.x, point.y);
        ReleaseDC(None, screen);
        (colour.0 != CLR_INVALID).then_some(colour.0)
    }
}

/// The circles for a set of buttons, close together as on a Mac: red at the window's outer corner, then yellow, then green,
/// whichever side the program has its buttons on. `area` is what the overlay covers (screen px).
fn spots_of(area: RECT, frame: RECT, buttons: &[Button], dpi: i32) -> Vec<Spot> {
    let px = |v: i32| v * dpi / 96;
    let tall = buttons.iter().map(|b| b.height).max().unwrap_or(0);
    let low = buttons.iter().map(|b| b.left).min().unwrap_or(0);
    let at_left = low < (frame.right - frame.left) / 2;
    [Kind::Close, Kind::Minimise, Kind::Maximise]
        .into_iter()
        .filter(|k| buttons.iter().any(|b| b.kind == *k))
        .enumerate()
        .map(|(i, kind)| {
            let from_edge = px(18) + i as i32 * px(20);
            let x = if at_left { frame.left + from_edge } else { frame.right - from_edge };
            Spot { kind, x: x - area.left, y: frame.top + tall / 2 - area.top, reach: px(6) }
        })
        .collect()
}

fn spot_at(spots: &[Spot], x: i32, y: i32) -> Option<usize> {
    spots.iter().position(|s| (x - s.x).pow(2) + (y - s.y).pow(2) <= s.reach.pow(2))
}

/// Does what the button stands for, as the window's own button would.
fn act(target: HWND, kind: Kind) {
    // SAFETY: plain window calls; the message carries no pointers
    unsafe {
        let style = GetWindowLongW(target, GWL_STYLE) as u32;
        let command = match kind {
            Kind::Close => SC_CLOSE,
            // (a window that offers no such button is left alone)
            Kind::Minimise if style & WS_MINIMIZEBOX.0 != 0 => SC_MINIMIZE,
            Kind::Maximise if style & WS_MAXIMIZEBOX.0 != 0 => if IsZoomed(target).as_bool() { SC_RESTORE } else { SC_MAXIMIZE },
            _ => return,
        };
        let _ = PostMessageW(Some(target), WM_SYSCOMMAND, WPARAM(command as usize), LPARAM(0));
    }
}

/// Draws the circles into the overlay, over `area` (screen px), on the title bar's own colour.
fn draw(overlay: HWND, area: RECT, spots: &[Spot], back: u32, under_pointer: Option<usize>, dpi: i32) {
    let (w, h) = (area.right - area.left, area.bottom - area.top);
    if w <= 0 || h <= 0 {
        return;
    }
    let info = BITMAPINFO { bmiHeader: BITMAPINFOHEADER { biSize: size_of::<BITMAPINFOHEADER>() as u32, biWidth: w, biHeight: -h, biPlanes: 1, biBitCount: 32, ..Default::default() }, ..Default::default() };
    // SAFETY: a top-down 32 bit bitmap of w by h, written only inside those bounds, then released with its device context
    unsafe {
        let screen = GetDC(None);
        let dc = CreateCompatibleDC(Some(screen));
        let mut bits = std::ptr::null_mut();
        if let Ok(bitmap) = CreateDIBSection(Some(screen), &info, DIB_RGB_COLORS, &mut bits, None, 0) {
            let pixels = std::slice::from_raw_parts_mut(bits.cast::<u32>(), (w * h) as usize);
            let back_rgb = [(back & 0xff) as f32, (back >> 8 & 0xff) as f32, (back >> 16 & 0xff) as f32];
            let radius = 6.0 * dpi as f32 / 96.0;
            for y in 0..h {
                for x in 0..w {
                    let mut rgb = back_rgb;
                    for (i, b) in spots.iter().enumerate() {
                        let (cx, cy) = (b.x as f32, b.y as f32);
                        let distance = ((x as f32 + 0.5 - cx).powi(2) + (y as f32 + 0.5 - cy).powi(2)).sqrt();
                        let cover = (radius + 0.5 - distance).clamp(0.0, 1.0);
                        if cover == 0.0 {
                            continue;
                        }
                        let mut colour: [f32; 3] = match b.kind {
                            Kind::Close => [255.0, 95.0, 87.0],
                            Kind::Minimise => [254.0, 188.0, 46.0],
                            Kind::Maximise => [40.0, 200.0, 64.0],
                        };
                        if under_pointer == Some(i) {
                            colour = colour.map(|c| c * 0.78);
                        }
                        for k in 0..3 {
                            rgb[k] += (colour[k] - rgb[k]) * cover;
                        }
                    }
                    pixels[(y * w + x) as usize] = 0xff00_0000 | (rgb[0] as u32) << 16 | (rgb[1] as u32) << 8 | rgb[2] as u32;
                }
            }
            let before = SelectObject(dc, bitmap.into());
            let at = POINT { x: area.left, y: area.top };
            let size = SIZE { cx: w, cy: h };
            let source = POINT::default();
            let blend = BLENDFUNCTION { BlendOp: AC_SRC_OVER as u8, BlendFlags: 0, SourceConstantAlpha: 255, AlphaFormat: AC_SRC_ALPHA as u8 };
            let _ = UpdateLayeredWindow(overlay, Some(screen), Some(&at), Some(&size), Some(dc), Some(&source), COLORREF(0), Some(&blend), ULW_ALPHA);
            SelectObject(dc, before);
            let _ = DeleteObject(bitmap.into());
        }
        let _ = DeleteDC(dc);
        ReleaseDC(None, screen);
    }
}

fn new_overlay() -> Option<HWND> {
    // SAFETY: a pop-up of our own registered class
    unsafe {
        let module = GetModuleHandleW(None).ok()?;
        let ex = WS_EX_LAYERED | WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW;
        CreateWindowExW(ex, LIGHTS, w!(""), WS_POPUP, 0, 0, 1, 1, None, None, Some(module.into()), None).ok()
    }
}

/// Keeps the overlay right above its window, so that what covers the window covers the circles too.
fn stack(overlay: HWND, target: HWND) {
    // SAFETY: plain window calls on live handles
    unsafe {
        let above = GetWindow(target, GW_HWNDPREV).ok().filter(|h| !h.0.is_null());
        if above == Some(overlay) {
            // (already in place; a new or hidden one there, over the window in front, still has to be shown, and a window cannot be
            // put after itself)
            if !IsWindowVisible(overlay).as_bool() {
                let _ = SetWindowPos(overlay, None, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_SHOWWINDOW);
            }
            return;
        }
        let topmost = GetWindowLongW(target, GWL_EXSTYLE) as u32 & WS_EX_TOPMOST.0 != 0;
        let after = above.unwrap_or(if topmost { HWND_TOPMOST } else { HWND_TOP });
        let _ = SetWindowPos(overlay, Some(after), 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_SHOWWINDOW);
    }
}

fn look() {
    let mut windows: Vec<HWND> = Vec::new();
    // SAFETY: the vector outlives the enumeration, which calls back on this thread
    let _ = unsafe { EnumWindows(Some(collect), LPARAM((&raw mut windows) as isize)) };
    let mut pointer = POINT::default();
    // SAFETY: plain read
    let _ = unsafe { GetCursorPos(&mut pointer) };
    ALL.with_borrow_mut(|all| {
        all.values_mut().for_each(|l| l.seen = false);
        // (asking a window costs a few dozen messages: a few windows a look, the rest in the next ones)
        let mut may_ask = 3;
        for h in windows {
            // SAFETY: a read of the window's class; our own windows are left out
            let ours = unsafe {
                let mut name = [0u16; 64];
                let n = GetClassNameW(h, &mut name).max(0) as usize;
                String::from_utf16_lossy(&name[..n]).starts_with("rustyfiles.TrafficLight")
            };
            if ours || !may_have_buttons(h) {
                continue;
            }
            let Some(frame) = frame_of(h) else { continue };
            let size = (frame.right - frame.left, frame.bottom - frame.top);
            if size.0 < 150 || size.1 < 80 {
                continue;
            }
            let key = h.0 as isize;
            let known = all.get(&key);
            if may_ask > 0 && known.is_none_or(|l| l.size != size || l.asked.elapsed() >= ASK_AGAIN) {
                may_ask -= 1;
                let buttons = if is_rustyfiles(h) {
                    rustyfiles_buttons(h, frame)
                } else {
                    // (where Windows draws the title bar, its word comes first: the window's own answers there are narrower than
                    // the buttons drawn, and the outermost one stayed in sight)
                    let mut buttons = if standard_title_bar(h, frame) { windows_buttons(h, frame) } else { Vec::new() };
                    if buttons.is_empty() {
                        buttons = ask_buttons(h, frame);
                    }
                    if buttons.is_empty() {
                        buttons = windows_buttons(h, frame);
                    }
                    buttons
                };
                let back = back_colour(h, frame, &buttons);
                let overlay = match known.map(|l| l.overlay) {
                    Some(o) => o,
                    None => match new_overlay() {
                        Some(o) => o,
                        None => continue,
                    },
                };
                // SAFETY: a read of the system's title bar colour, for a window whose own has not been seen yet
                let back = back.or_else(|| known.map(|l| l.back)).unwrap_or_else(|| unsafe { GetSysColor(COLOR_WINDOW) });
                let drawn = known.and_then(|l| l.drawn);
                all.insert(key, Lights { overlay, spots: known.map(|l| l.spots.clone()).unwrap_or_default(), pressed: known.and_then(|l| l.pressed), buttons, asked: Instant::now(), size, back, drawn, seen: true });
            }
            let Some(l) = all.get_mut(&key) else { continue };
            l.seen = true;
            let (Some(low), Some(high), Some(tall)) = (l.buttons.iter().map(|b| b.left).min(), l.buttons.iter().map(|b| b.right).max(), l.buttons.iter().map(|b| b.height).max()) else {
                // SAFETY: our own window
                let _ = unsafe { ShowWindow(l.overlay, SW_HIDE) };
                l.drawn = None;
                continue;
            };
            // SAFETY: a plain read
            let dpi = unsafe { GetDpiForWindow(h) }.max(96) as i32;
            // (out to the window's own edges where the buttons nearly reach them: a program lights the whole of a button under the
            // pointer, and a line of it showed beside the overlay)
            let near = 12 * dpi / 96;
            let low = if low < near { 0 } else { low };
            let high = if size.0 - high < near { size.0 } else { high };
            let area = RECT { left: frame.left + low, top: frame.top, right: frame.left + high, bottom: frame.top + tall };
            l.spots = spots_of(area, frame, &l.buttons, dpi);
            let under = spot_at(&l.spots, pointer.x - area.left, pointer.y - area.top);
            stack(l.overlay, h);
            if l.drawn != Some((area, l.back, under)) {
                draw(l.overlay, area, &l.spots, l.back, under, dpi);
                l.drawn = Some((area, l.back, under));
            }
        }
        all.retain(|_, l| {
            if !l.seen {
                // SAFETY: our own window, on the thread that made it
                let _ = unsafe { DestroyWindow(l.overlay) };
            }
            l.seen
        });
    });
}
