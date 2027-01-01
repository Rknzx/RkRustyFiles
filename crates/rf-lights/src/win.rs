use std::cell::{Cell, RefCell};
use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::sync::mpsc::{Receiver, Sender, channel};
use std::time::{Duration, Instant};

use windows::Win32::Foundation::*;
use windows::Win32::Graphics::Dwm::{DWMWA_CAPTION_BUTTON_BOUNDS, DWMWA_CLOAKED, DWMWA_EXTENDED_FRAME_BOUNDS, DwmGetWindowAttribute};
use windows::Win32::Graphics::Gdi::*;
use windows::Win32::Security::{GetSidSubAuthority, GetSidSubAuthorityCount, GetTokenInformation, TOKEN_MANDATORY_LABEL, TOKEN_QUERY, TokenIntegrityLevel};
use windows::Win32::System::LibraryLoader::GetModuleHandleW;
use windows::Win32::System::SystemServices::MK_LBUTTON;
use windows::Win32::System::Threading::{AttachThreadInput, CreateMutexW, GetCurrentProcess, GetCurrentThread, GetCurrentThreadId, OpenProcess, OpenProcessToken, PROCESS_NAME_WIN32, PROCESS_POWER_THROTTLING_CURRENT_VERSION, PROCESS_POWER_THROTTLING_EXECUTION_SPEED, PROCESS_POWER_THROTTLING_STATE, PROCESS_QUERY_LIMITED_INFORMATION, PROCESS_SYNCHRONIZE, ProcessPowerThrottling, QueryFullProcessImageNameW, SetProcessInformation, SetThreadPriority, THREAD_PRIORITY_ABOVE_NORMAL, THREAD_PRIORITY_TIME_CRITICAL, WaitForSingleObject};
use windows::Win32::UI::Accessibility::{HWINEVENTHOOK, SetWinEventHook};
use windows::Win32::UI::HiDpi::{DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2, GetDpiForWindow, GetSystemMetricsForDpi, SetProcessDpiAwarenessContext};
use windows::Win32::UI::Input::KeyboardAndMouse::{GetAsyncKeyState, GetKeyboardState, ReleaseCapture, SetCapture, SetKeyboardState, VK_LBUTTON, VK_RBUTTON};
use windows::Win32::UI::WindowsAndMessaging::*;
use windows::core::{BOOL, PCWSTR, w};

use crate::settings;
use rf_lights::look::{self, Look};

const CONTROL: PCWSTR = w!("rustyfiles.TrafficLights");
/// Asks the running copy to read the circles' look again.
const LOOK_CHANGED: u32 = WM_APP + 1;
/// The reader has read a title bar's colour.
const READ_DONE: u32 = WM_APP + 2;
const LIGHTS: PCWSTR = w!("rustyfiles.TrafficLight");
const RUN_KEY: &str = r"Software\Microsoft\Windows\CurrentVersion\Run";
const RUN_NAME: &str = "rustyfiles Traffic Lights";
/// Marks a window whose buttons are switched off for a move, so that one left so is put right at the next start.
const NO_BUTTONS: PCWSTR = w!("rustyfiles.TrafficLights.NoButtons");

/// How often the windows are looked at.
const EVERY_MS: u32 = 30;
/// How often a window is asked for its buttons again with nothing changed.
const ASK_AGAIN: Duration = Duration::from_millis(1500);
/// How often a title bar's colour is read while nothing says it may have changed: the window in front, and one behind. A read is a
/// copy from the screen, which takes milliseconds and makes Windows' compositor work too.
const FRONT_AGAIN: Duration = Duration::from_millis(90);
const READ_AGAIN: Duration = Duration::from_millis(1000);
/// After something that may change a title bar's colour, it is read at every look for this long: the colours fade from one to the
/// other. Every title bar after another window came to the front, one was let go of or Windows changed its theme; only the one in
/// front after a click or a new title, which a program may repeat for as long as it runs.
const FRESH_FOR: Duration = Duration::from_millis(600);
/// How long a window just brought to the front has its cover above all, wherever the pointer is: Windows raises it a moment
/// after it says so, and what is listed above it until then is on its way down.
const CAME_FOR: Duration = Duration::from_millis(200);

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
#[derive(Clone, Copy, PartialEq)]
struct Spot {
    kind: Kind,
    x: i32,
    y: i32,
    /// How far from its middle it is drawn, and takes the pointer.
    radius: f32,
    /// The window cannot do this (it may not be maximised, say): the circle is grey.
    dead: bool,
}

/// What is drawn in an overlay: it is drawn again only when this changes.
#[derive(Clone, PartialEq)]
struct Picture {
    size: (i32, i32),
    spots: Vec<Spot>,
    back: Vec<u32>,
    look: Look,
    /// The circle under the pointer.
    under: Option<usize>,
    /// The pointer is on the circles or between them: they show their signs, as on a Mac.
    signs: bool,
    /// Whether the cover reaches the window's left and right edge: the window's own outermost column is left to be seen there.
    edges: (bool, bool),
    /// The circles alone, with nothing round them: there is nothing under them to cover.
    bare: bool,
}

struct Lights {
    overlay: HWND,
    spots: Vec<Spot>,
    /// The circle the left button went down on.
    pressed: Option<Kind>,
    /// Where the left button went down beside the circles (the overlay's own px): pulled from there, the window comes along.
    held: Option<(i32, i32)>,
    buttons: Vec<Button>,
    /// Which of close, maximise and minimise the window does not offer.
    dead: [bool; 3],
    asked: Instant,
    /// The visible window's size when it was asked, and the one the buttons are placed for now.
    asked_size: (i32, i32),
    size: (i32, i32),
    /// How far inside the window's own rectangle the visible window lies (the resize borders are not drawn), and whether it
    /// was maximised and at what scale when that was so: the borders stay while those do.
    insets: RECT,
    shape: (bool, i32),
    /// The title bar's colour row by row from its top (0x00RRGGBB), so that the program's own marks are covered.
    back: Vec<u32>,
    /// When the title bar's colour was last looked for.
    read: Option<Instant>,
    /// No colour has been read for it yet.
    unread: bool,
    /// The reader has been asked for its colour and has not answered.
    reading: bool,
    drawn: Option<Picture>,
    /// The buttons are ones Windows draws itself, which can be switched off.
    native: bool,
    /// They are switched off, for a move.
    bare: bool,
    /// Where the overlay stands on screen.
    at: (i32, i32),
    seen: bool,
}

/// A window being pulled by the empty part of its cover.
#[derive(Clone, Copy)]
struct Drag {
    target: isize,
    /// The window's thread, whose input this one shares while Windows moves the window.
    thread: u32,
    timer: usize,
    /// When the pull began, and where the pointer and the window were then.
    since: Instant,
    at: POINT,
    was: RECT,
    /// Windows has begun to move it.
    started: bool,
    /// Since when the button has been up, and where the pointer was when it came up.
    up: Option<(Instant, POINT)>,
    /// The window is moved from here: where the pointer holds it, from its corner.
    carried: Option<POINT>,
    /// Where the pointer was when the window was last asked to follow it.
    sent: POINT,
}

/// A title bar whose colour is to be read. That is done off the thread that places the covers: a read from the screen takes some
/// 15 to 60 ms where no graphics card helps, and a switch to another window waited behind it.
struct Read {
    window: isize,
    area: RECT,
    frame: RECT,
    dpi: i32,
}

/// What a title bar was read to be: its window, and its colour row by row.
type Told = (isize, Option<Vec<u32>>);

thread_local! {
    static READER: RefCell<Option<(Sender<Read>, Receiver<Told>)>> = const { RefCell::new(None) };
    static ALL: RefCell<HashMap<isize, Lights>> = RefCell::new(HashMap::new());
    /// The window its user is moving or resizing, or 0.
    static MOVING: Cell<isize> = const { Cell::new(0) };
    /// The window whose buttons are switched off for that, or 0.
    static STRIPPED: Cell<isize> = const { Cell::new(0) };
    static FRESH_UNTIL: Cell<Option<Instant>> = const { Cell::new(None) };
    static FRONT_FRESH_UNTIL: Cell<Option<Instant>> = const { Cell::new(None) };
    /// The window that came to the front, and until when it counts as just come.
    static CAME: Cell<Option<(isize, Instant)>> = const { Cell::new(None) };
    /// The window last seen in front.
    static LAST_FRONT: Cell<isize> = const { Cell::new(0) };
    /// Each window's cover and where it belongs. Apart from `ALL`, so that a window coming forward has its cover put over it at
    /// once, also while a look is under way and waits for a window that is slow to answer.
    static PLACES: RefCell<HashMap<isize, (isize, RECT)>> = RefCell::new(HashMap::new());
    static LOOK: Cell<Look> = const { Cell::new(look::DEFAULT) };
    /// The file this program runs from, links followed, as it was at the start; and the newer version last started from here.
    static OWN: RefCell<PathBuf> = const { RefCell::new(PathBuf::new()) };
    static TRIED: RefCell<String> = const { RefCell::new(String::new()) };
    static DRAG: Cell<Option<Drag>> = const { Cell::new(None) };
}

pub fn wide(s: &str) -> Vec<u16> {
    s.encode_utf16().chain(Some(0)).collect()
}

pub fn say(text: &str) {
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

pub fn at_sign_in(on: bool) {
    let Ok(key) = windows_registry::CURRENT_USER.create(RUN_KEY) else { return };
    if on {
        if let Some(path) = own_path() {
            let _ = key.set_string(RUN_NAME, format!("\"{}\" --start", path.display()));
        }
    } else {
        let _ = key.remove_value(RUN_NAME);
    }
}

/// The program of another version installed beside this one: rustyfiles updates an add-on while it runs.
fn successor(own: &Path) -> Option<(String, PathBuf)> {
    let install = own.parent()?.parent()?;
    let text = std::fs::read_to_string(install.join("installed.json")).ok()?;
    let version = text.split("\"version\"").nth(1)?.split('"').nth(1)?.to_string();
    if version == env!("CARGO_PKG_VERSION") || !version.chars().all(|c| c.is_ascii_alphanumeric() || ".-+".contains(c)) {
        return None;
    }
    let program = install.join(&version).join(own.file_name()?);
    (std::fs::canonicalize(&program).ok()? != own).then_some((version, program))
}

/// Starts the newly installed version, which ends this one and takes its place. Once a version: one that fails is left be.
fn hand_over() {
    let Some((version, program)) = OWN.with_borrow(|own| successor(own)) else { return };
    if TRIED.with_borrow(|tried| *tried == version) {
        return;
    }
    TRIED.set(version);
    let _ = std::process::Command::new(program).args(["--start", "--replace"]).spawn();
}

/// The version of the running copy (its hidden window is named after it; versions up to 0.1.6 named it nothing).
pub fn running_version() -> Option<String> {
    let mut name = [0u16; 32];
    // SAFETY: plain window calls; the buffer's length is passed with it
    let len = unsafe { GetWindowTextW(FindWindowW(CONTROL, None).ok()?, &mut name) };
    Some(String::from_utf16_lossy(&name[..len.max(0) as usize]))
}

/// Whether the program that draws the circles is there.
pub fn running() -> bool {
    // SAFETY: a look-up by class name
    unsafe { FindWindowW(CONTROL, None) }.is_ok()
}

/// Ends the running copy, and waits (up to three seconds) until its process is gone: it holds the name that says the circles are
/// on until then, and a new one started meanwhile would leave at once. False when there was none, or it stayed.
pub fn stop_running() -> bool {
    // SAFETY: plain window and process calls; a window or process that went meanwhile makes them fail harmlessly
    unsafe {
        let Ok(other) = FindWindowW(CONTROL, None) else { return false };
        let mut id = 0;
        GetWindowThreadProcessId(other, Some(&mut id));
        let process = OpenProcess(PROCESS_SYNCHRONIZE, false, id);
        let asked = PostMessageW(Some(other), WM_CLOSE, WPARAM(0), LPARAM(0)).is_ok();
        let Ok(process) = process else { return false };
        let ended = asked && WaitForSingleObject(process, 3000) == WAIT_OBJECT_0;
        let _ = CloseHandle(process);
        ended
    }
}

/// Tells the running copy that the circles' look changed.
pub fn tell_look() {
    // SAFETY: a message without pointers to a window that may be gone, which fails harmlessly
    unsafe {
        if let Ok(other) = FindWindowW(CONTROL, None) {
            let _ = PostMessageW(Some(other), LOOK_CHANGED, WPARAM(0), LPARAM(0));
        }
    }
}

pub fn run() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let has = |a: &str| args.iter().any(|x| x == a);
    if has("--uninstall") {
        at_sign_in(false);
        stop_running();
        // SAFETY: as above
        unsafe {
            if let Ok(window) = FindWindowW(settings::CLASS, None) {
                let _ = PostMessageW(Some(window), WM_CLOSE, WPARAM(0), LPARAM(0));
            }
        }
        look::forget();
        return;
    }
    // (opened by hand, or by rustyfiles' Open: the window; `--start` draws the circles)
    if !has("--start") {
        settings::show();
        return;
    }
    // SAFETY: standard set-up of a hidden control window and its message loop, all on this thread
    unsafe {
        let _ = SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
        // (started by an older version that found this one installed)
        if has("--replace") {
            stop_running();
        }
        let _one = CreateMutexW(None, false, w!("Local\\RustyfilesTrafficLights"));
        if GetLastError() == ERROR_ALREADY_EXISTS {
            return;
        }
        LOOK.set(look::load());
        // (Windows may slow a program with no window of its own down to save power, and the circles would trail a dragged window)
        let full_speed = PROCESS_POWER_THROTTLING_STATE { Version: PROCESS_POWER_THROTTLING_CURRENT_VERSION, ControlMask: PROCESS_POWER_THROTTLING_EXECUTION_SPEED, StateMask: 0 };
        let _ = SetProcessInformation(GetCurrentProcess(), ProcessPowerThrottling, (&raw const full_speed).cast(), size_of::<PROCESS_POWER_THROTTLING_STATE>() as u32);
        // (one ended in the middle of a move left that window without its buttons)
        let mut windows: Vec<HWND> = Vec::new();
        let _ = EnumWindows(Some(collect), LPARAM((&raw mut windows) as isize));
        for h in windows.into_iter().filter(|&h| !GetPropW(h, NO_BUTTONS).is_invalid()) {
            buttons_on(h);
        }
        let Ok(module) = GetModuleHandleW(None) else { return };
        for (name, procedure) in [(CONTROL, control_proc as unsafe extern "system" fn(HWND, u32, WPARAM, LPARAM) -> LRESULT), (LIGHTS, light_proc)] {
            let class = WNDCLASSEXW { cbSize: size_of::<WNDCLASSEXW>() as u32, style: CS_DBLCLKS, lpfnWndProc: Some(procedure), hInstance: module.into(), lpszClassName: name, hCursor: LoadCursorW(None, IDC_ARROW).unwrap_or_default(), ..Default::default() };
            RegisterClassExW(&class);
        }
        let version = wide(env!("CARGO_PKG_VERSION"));
        let Ok(control) = CreateWindowExW(WS_EX_TOOLWINDOW, CONTROL, PCWSTR(version.as_ptr()), WS_POPUP, 0, 0, 0, 0, None, None, Some(module.into()), None) else { return };
        start_reader(control);
        // (a switch is followed within a moment also while other programs, a recorder say, keep the processor busy: this thread
        // sleeps nearly always and does little when woken. The reader stays at the usual priority)
        hurry(false);
        SetTimer(Some(control), 1, EVERY_MS, None);
        SetTimer(Some(control), 2, 3000, None);
        if let Ok(own) = std::env::current_exe().and_then(std::fs::canonicalize) {
            OWN.set(own);
        }
        for (first, last) in [
            (EVENT_SYSTEM_FOREGROUND, EVENT_SYSTEM_FOREGROUND),
            (EVENT_SYSTEM_MOVESIZESTART, EVENT_SYSTEM_MOVESIZEEND),
            (EVENT_SYSTEM_MINIMIZESTART, EVENT_SYSTEM_MINIMIZEEND),
            (EVENT_OBJECT_DESTROY, EVENT_OBJECT_HIDE),
            (EVENT_OBJECT_LOCATIONCHANGE, EVENT_OBJECT_LOCATIONCHANGE),
            (EVENT_OBJECT_NAMECHANGE, EVENT_OBJECT_NAMECHANGE),
        ] {
            SetWinEventHook(first, last, None, Some(on_event), 0, 0, WINEVENT_OUTOFCONTEXT | WINEVENT_SKIPOWNPROCESS);
        }
        let mut msg = MSG::default();
        while GetMessageW(&mut msg, None, 0, 0).as_bool() {
            DispatchMessageW(&msg);
        }
    }
}

/// Starts the thread that reads title bars' colours, which tells `control` of each one read.
fn start_reader(control: HWND) {
    let (ask, asked) = channel::<Read>();
    let (tell, told) = channel::<Told>();
    let control = control.0 as isize;
    std::thread::spawn(move || {
        for r in asked {
            let rows = read_back(HWND(r.window as *mut _), r.area, r.frame, r.dpi);
            if tell.send((r.window, rows)).is_err() {
                break;
            }
            // SAFETY: a message without pointers
            let _ = unsafe { PostMessageW(Some(HWND(control as *mut _)), READ_DONE, WPARAM(0), LPARAM(0)) };
        }
    });
    READER.set(Some((ask, told)));
}

/// Puts what has been read on the covers.
fn take_reads(all: &mut HashMap<isize, Lights>) {
    READER.with_borrow(|reader| {
        let Some((_, told)) = reader else { return };
        while let Ok((key, rows)) = told.try_recv() {
            let Some(l) = all.get_mut(&key) else { continue };
            l.reading = false;
            let Some(rows) = rows else { continue };
            l.unread = false;
            if rows == l.back {
                continue;
            }
            l.back = rows;
            // (a window on the move is painted by what follows it)
            if l.drawn.is_none() || MOVING.get() != 0 {
                continue;
            }
            let h = HWND(key as *mut _);
            // SAFETY: a plain read
            let dpi = unsafe { GetDpiForWindow(h) }.max(96) as i32;
            if let Some(frame) = frame_of(h)
                && let Some(area) = area_of(&l.buttons, frame, dpi)
            {
                paint(l, area, frame, dpi);
            }
        }
    });
}

/// What a mouse message on a cover asks for.
enum Asked {
    /// A circle was pressed and let go of, or the bare part was pressed twice.
    Do(Kind),
    /// The bare part was pressed: the pointer is followed until it is let go of or pulls.
    Hold,
    Pull,
    /// Let go of without having pulled: as a click on a title bar, it brings the window forward.
    Clicked,
    LetGo,
    /// The right button on the bare part: the window's own menu, there (the overlay's own px).
    Menu(i32, i32),
}

unsafe extern "system" fn light_proc(h: HWND, m: u32, w: WPARAM, l: LPARAM) -> LRESULT {
    match m {
        // (the window the circles stand on keeps the keyboard)
        WM_MOUSEACTIVATE => LRESULT(MA_NOACTIVATE as isize),
        WM_LBUTTONDOWN | WM_LBUTTONDBLCLK | WM_MOUSEMOVE | WM_LBUTTONUP | WM_RBUTTONUP | WM_TIMER => {
            let (x, y, down) = match m {
                WM_TIMER => {
                    let mut at = POINT::default();
                    // SAFETY: plain reads into a point
                    unsafe {
                        let _ = GetCursorPos(&mut at);
                        let _ = ScreenToClient(h, &mut at);
                        (at.x, at.y, button_down())
                    }
                }
                _ => (l.0 as i16 as i32, (l.0 >> 16) as i16 as i32, w.0 & MK_LBUTTON.0 as usize != 0),
            };
            // SAFETY: plain reads of the system's measures
            let slack = unsafe { (GetSystemMetrics(SM_CXDRAG), GetSystemMetrics(SM_CYDRAG)) };
            let asked = ALL.with(|all| {
                let mut all = all.try_borrow_mut().ok()?;
                let (&target, lights) = all.iter_mut().find(|(_, lights)| lights.overlay == h)?;
                let under = spot_at(&lights.spots, x, y).map(|i| lights.spots[i].kind);
                let asked = match m {
                    WM_RBUTTONUP if under.is_some() => return None,
                    WM_RBUTTONUP => Asked::Menu(x, y),
                    // (the timer's, while held: a quick pull is out of the cover before a move over it is seen, and one in the
                    // background hears of the mouse only while it is over itself)
                    WM_TIMER | WM_MOUSEMOVE => {
                        let (from_x, from_y) = lights.held?;
                        if down && (x - from_x).abs() < slack.0 && (y - from_y).abs() < slack.1 {
                            return None;
                        }
                        lights.held = None;
                        if down { Asked::Pull } else { Asked::LetGo }
                    }
                    WM_LBUTTONUP => {
                        // (only a press and a release on the same circle count)
                        let pressed = lights.pressed.take();
                        match under.filter(|k| Some(*k) == pressed) {
                            Some(kind) => Asked::Do(kind),
                            None => lights.held.take().map(|_| Asked::Clicked)?,
                        }
                    }
                    _ if under.is_some() => {
                        lights.pressed = under;
                        return None;
                    }
                    // (twice on a title bar maximises the window, or puts it back)
                    WM_LBUTTONDBLCLK => Asked::Do(Kind::Maximise),
                    _ => {
                        lights.held = Some((x, y));
                        Asked::Hold
                    }
                };
                Some((HWND(target as *mut _), asked))
            });
            // (done with the covers let go of: these calls can send messages back here)
            // SAFETY: our own window's hold on the mouse, and messages without pointers
            if let Some((target, asked)) = asked {
                unsafe {
                    match asked {
                        Asked::Do(kind) => act(target, kind),
                        Asked::Hold => {
                            SetCapture(h);
                            SetTimer(Some(h), 1, 10, None);
                        }
                        Asked::Pull => {
                            let_go(h);
                            pull(target);
                        }
                        Asked::Clicked => {
                            let_go(h);
                            let _ = SetForegroundWindow(target);
                        }
                        Asked::LetGo => let_go(h),
                        Asked::Menu(x, y) => {
                            let mut at = POINT { x, y };
                            let _ = ClientToScreen(h, &mut at);
                            let _ = SetForegroundWindow(target);
                            // (the message the taskbar sends to have a window show its own menu at a point)
                            let at = LPARAM(((at.y as u16 as u32) << 16 | at.x as u16 as u32) as isize);
                            let _ = PostMessageW(Some(target), 0x0313, WPARAM(0), at);
                        }
                    }
                }
            }
            LRESULT(0)
        }
        // SAFETY: the default handling of our own window's message
        _ => unsafe { DefWindowProcW(h, m, w, l) },
    }
}

/// Ends a hold on a cover's bare part: the mouse, and the timer that watches it.
fn let_go(h: HWND) {
    // SAFETY: our own window's hold on the mouse, and its timer
    unsafe {
        let _ = ReleaseCapture();
        let _ = KillTimer(Some(h), 1);
    }
}

/// Has Windows move another program's window from a press on ours, as it moves one pulled by its title bar (and snaps it).
/// It does so only while the two share their input, so they share it until the button is let go. A Store app's window
/// (Settings for one) takes no notice of being asked, and some windows' input cannot be shared: those are moved from here.
fn pull(target: HWND) {
    end_drag();
    // SAFETY: messages without pointers, plain reads, and two threads' input joined and, by the timer below, parted again
    unsafe {
        // (a program that hangs would hold our input up with its own)
        if IsHungAppWindow(target).as_bool() {
            return;
        }
        let thread = GetWindowThreadProcessId(target, None);
        let mut name = [0u16; 32];
        let n = GetClassNameW(target, &mut name).max(0) as usize;
        let store = w!("ApplicationFrameWindow").as_wide() == &name[..n];
        if thread == 0 {
            return;
        }
        let joined = !store && AttachThreadInput(GetCurrentThreadId(), thread, true).as_bool();
        let (mut at, mut was) = (POINT::default(), RECT::default());
        let _ = GetCursorPos(&mut at);
        let _ = GetWindowRect(target, &mut was);
        let _ = SetForegroundWindow(target);
        let timer = SetTimer(None, 0, 10, Some(dragging));
        let carried = (!joined).then(|| grip_of(target, at));
        DRAG.set(Some(Drag { target: target.0 as isize, thread, timer, since: Instant::now(), at, was, started: false, up: None, carried, sent: at }));
        if !joined {
            return;
        }
        // (joining resets which keys are down, and Windows starts no move with the button up)
        let mut keys = [0u8; 256];
        if GetKeyboardState(&mut keys).is_ok() {
            keys[VK_LBUTTON.0 as usize] |= 0x80;
            let _ = SetKeyboardState(&keys);
        }
        let _ = PostMessageW(Some(target), WM_SYSCOMMAND, WPARAM((SC_MOVE | HTCAPTION) as usize), LPARAM(0));
    }
}

/// Parts the two inputs again (a thread that has ended is simply refused).
fn part(thread: u32) {
    // SAFETY: undoes the joining in `pull`
    let _ = unsafe { AttachThreadInput(GetCurrentThreadId(), thread, false) };
}

fn end_drag() {
    let Some(drag) = DRAG.take() else { return };
    // SAFETY: our own timer
    let _ = unsafe { KillTimer(None, drag.timer) };
    if drag.carried.is_none() {
        part(drag.thread);
    }
}

/// Follows a pull until the button is up and the window's move has ended: parted any sooner, a window can miss the release
/// and stay stuck to the mouse.
unsafe extern "system" fn dragging(_: HWND, _: u32, _: usize, _: u32) {
    let Some(mut drag) = DRAG.get() else { return };
    let target = HWND(drag.target as *mut _);
    // SAFETY: plain reads (`info` states its own size), a message without pointers, and moves of the pulled window
    unsafe {
        let down = button_down();
        let mut info = GUITHREADINFO { cbSize: size_of::<GUITHREADINFO>() as u32, ..Default::default() };
        let moving = drag.carried.is_none() && GetGUIThreadInfo(drag.thread, &mut info).is_ok() && info.flags.0 & GUI_INMOVESIZE.0 != 0;
        drag.started |= moving || MOVING.get() == drag.target;
        if let Some(grip) = drag.carried {
            let mut pointer = POINT::default();
            let _ = GetCursorPos(&mut pointer);
            // (only when the pointer has moved: a slow program must not be left a queue of moves to work through. The last
            // stretch before the button came up is still to be made)
            if pointer != drag.sent {
                drag.sent = pointer;
                carry(target, pointer, grip);
            }
            if !down {
                drop_at(target, pointer);
                return end_drag();
            }
        } else if down {
            drag.up = None;
            // (a window that answers and has still begun no move takes no notice of being asked: it is moved from here)
            if !drag.started && drag.since.elapsed() >= Duration::from_millis(300) && SendMessageTimeoutW(target, WM_NULL, WPARAM(0), LPARAM(0), SMTO_ABORTIFHUNG, 5, None).0 != 0 {
                part(drag.thread);
                drag.carried = Some(grip_of(target, drag.at));
            }
        } else {
            let (up, released) = *drag.up.get_or_insert_with(|| {
                let mut pointer = POINT::default();
                let _ = GetCursorPos(&mut pointer);
                (Instant::now(), pointer)
            });
            // (a moment for a busy program to begin the move it was asked for; a move that never ends is given up on)
            if up.elapsed() >= Duration::from_secs(2) || (!moving && up.elapsed() >= Duration::from_millis(150)) {
                // (let go of before any move had begun, and sooner than the window is taken over above: a quick flick of a
                // window that takes no notice of being asked. It goes where the pointer took it all the same)
                let mut now = RECT::default();
                // (only one that answers now: a busy one may yet take up what it was asked, and is left to)
                let ignored = !drag.started && released != drag.at && GetWindowRect(target, &mut now).is_ok() && now == drag.was && SendMessageTimeoutW(target, WM_NULL, WPARAM(0), LPARAM(0), SMTO_ABORTIFHUNG, 5, None).0 != 0;
                // (parted first: of a window that shares our input, Windows waits for the move instead of posting it)
                end_drag();
                if ignored {
                    carry(target, released, grip_of(target, drag.at));
                    drop_at(target, released);
                }
                return;
            }
        }
    }
    DRAG.set(Some(drag));
}

/// Puts a window we move ourselves where the pointer holds it. Asked, not waited for: a slow program must not stall us.
/// Whether the button that drags is down.
fn button_down() -> bool {
    // SAFETY: plain reads
    unsafe {
        // (the physical button: a left-handed set-up has swapped them)
        let button = if GetSystemMetrics(SM_SWAPBUTTON) != 0 { VK_RBUTTON } else { VK_LBUTTON };
        GetAsyncKeyState(button.0 as i32) < 0
    }
}

fn carry(target: HWND, pointer: POINT, grip: POINT) {
    // SAFETY: a request without pointers
    let _ = unsafe { SetWindowPos(target, None, pointer.x - grip.x, pointer.y - grip.y, 0, 0, SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_ASYNCWINDOWPOS) };
}

/// Where a pointer at `at` holds a window we move ourselves; a maximised one is put back first, held at the same share of
/// its width, as Windows does.
fn grip_of(target: HWND, at: POINT) -> POINT {
    let mut window = RECT::default();
    let mut place = WINDOWPLACEMENT { length: size_of::<WINDOWPLACEMENT>() as u32, ..Default::default() };
    // SAFETY: plain reads (`place` states its own size), and a request to restore
    unsafe {
        let _ = GetWindowRect(target, &mut window);
        let mut x = at.x - window.left;
        if IsZoomed(target).as_bool() && GetWindowPlacement(target, &mut place).is_ok() {
            x = x * (place.rcNormalPosition.right - place.rcNormalPosition.left) / (window.right - window.left).max(1);
            let _ = ShowWindowAsync(target, SW_RESTORE);
        }
        POINT { x, y: at.y - window.top }
    }
}

/// A window we moved, let go of at the top of a screen, is maximised.
fn drop_at(target: HWND, pointer: POINT) {
    let mut screen = MONITORINFO { cbSize: size_of::<MONITORINFO>() as u32, ..Default::default() };
    // SAFETY: plain reads (`screen` states its own size), and a request to maximise
    unsafe {
        let at_top = GetMonitorInfoW(MonitorFromPoint(pointer, MONITOR_DEFAULTTONEAREST), &mut screen).as_bool() && pointer.y <= screen.rcMonitor.top + 1;
        if at_top && GetWindowLongW(target, GWL_STYLE) as u32 & WS_MAXIMIZEBOX.0 != 0 {
            let _ = ShowWindowAsync(target, SW_MAXIMIZE);
        }
    }
}

unsafe extern "system" fn control_proc(h: HWND, m: u32, wp: WPARAM, lp: LPARAM) -> LRESULT {
    // SAFETY: our own window on this thread
    unsafe {
        match m {
            WM_TIMER => {
                if wp.0 == 2 { hand_over() } else { look() }
                LRESULT(0)
            }
            // (a change of theme or of Windows' colours: title bars change theirs)
            WM_SETTINGCHANGE | WM_THEMECHANGED | WM_SYSCOLORCHANGE | WM_DWMCOLORIZATIONCOLORCHANGED => {
                freshen();
                DefWindowProcW(h, m, wp, lp)
            }
            READ_DONE => {
                ALL.with(|all| {
                    // (busy: a look is under way, and the next one takes it)
                    if let Ok(mut all) = all.try_borrow_mut() {
                        take_reads(&mut all);
                    }
                });
                LRESULT(0)
            }
            LOOK_CHANGED => {
                LOOK.set(look::load());
                look();
                LRESULT(0)
            }
            WM_DESTROY => {
                end_move();
                PostQuitMessage(0);
                LRESULT(0)
            }
            _ => DefWindowProcW(h, m, wp, lp),
        }
    }
}

/// What Windows tells of other programs' windows, on this thread between two messages.
unsafe extern "system" fn on_event(_: HWINEVENTHOOK, event: u32, h: HWND, object: i32, child: i32, _: u32, _: u32) {
    if object != OBJID_WINDOW.0 || child != 0 || h.0.is_null() {
        return;
    }
    match event {
        EVENT_OBJECT_LOCATIONCHANGE => follow(h),
        // (a browser switching tabs, or a program going to another page: the next look reads it)
        // SAFETY: a plain read
        EVENT_OBJECT_NAMECHANGE if unsafe { GetForegroundWindow() } == h => freshen_front(),
        EVENT_SYSTEM_MOVESIZESTART => begin_move(h),
        EVENT_SYSTEM_MOVESIZEEND => {
            end_move();
            freshen();
            look();
        }
        EVENT_SYSTEM_FOREGROUND | EVENT_SYSTEM_MINIMIZEEND => {
            // (not for one that another has followed by now: this may be read a moment late)
            // SAFETY: a plain read
            let front = unsafe { GetForegroundWindow() };
            if front == h || front.0.is_null() {
                came_forward(h);
            }
            let windows = all_windows();
            settle(&windows, &Raisers::now(&windows));
            freshen();
            look();
        }
        EVENT_SYSTEM_MINIMIZESTART | EVENT_OBJECT_HIDE | EVENT_OBJECT_DESTROY => hide(h),
        _ => {}
    }
}

/// A window is being moved or resized. The cover follows it, a moment behind at times, and what lies under it then showed:
/// where Windows itself draws the buttons they are switched off for as long, and only the circles are drawn.
fn begin_move(h: HWND) {
    end_move();
    MOVING.set(h.0 as isize);
    hurry(true);
    let native = ALL.with(|all| all.try_borrow().is_ok_and(|all| all.get(&(h.0 as isize)).is_some_and(|l| l.native)));
    // (the buttons go first: the cover is opened only once nothing lies under it)
    if native && buttons_off(h) {
        // (the move may have ended while Windows was telling the window of the change)
        if MOVING.get() == h.0 as isize {
            set_bare(h, true);
        } else {
            end_move();
        }
    }
}

/// The move is over: the cover closes, and then the buttons come back under it.
fn end_move() {
    if MOVING.replace(0) != 0 {
        hurry(false);
    }
    let stripped = STRIPPED.take();
    if stripped != 0 {
        let h = HWND(stripped as *mut _);
        set_bare(h, false);
        buttons_on(h);
    }
}

/// While a window is moved this thread goes before others, so that a busy computer does not hold the circles back.
fn hurry(on: bool) {
    // SAFETY: the priority of our own thread
    let _ = unsafe { SetThreadPriority(GetCurrentThread(), if on { THREAD_PRIORITY_TIME_CRITICAL } else { THREAD_PRIORITY_ABOVE_NORMAL }) };
}

fn set_bare(h: HWND, bare: bool) {
    ALL.with(|all| {
        let Ok(mut all) = all.try_borrow_mut() else { return };
        if let Some(l) = all.get_mut(&(h.0 as isize)) {
            l.bare = bare;
        }
    });
    follow(h);
}

/// Switches off the buttons Windows draws in a window's title bar (with them goes its small icon, until they are back).
fn buttons_off(h: HWND) -> bool {
    // SAFETY: reads and a change of another program's window style, which Windows refuses where it should; no pointers
    unsafe {
        let style = GetWindowLongW(h, GWL_STYLE) as u32;
        if IsHungAppWindow(h).as_bool() || style & WS_SYSMENU.0 == 0 || SetPropW(h, NO_BUTTONS, Some(HANDLE(std::ptr::without_provenance_mut(1)))).is_err() {
            return false;
        }
        // (noted before the change: the calls that make it can bring the end of the move in with them)
        STRIPPED.set(h.0 as isize);
        SetWindowLongW(h, GWL_STYLE, (style & !WS_SYSMENU.0) as i32);
        if STRIPPED.get() == h.0 as isize && GetWindowLongW(h, GWL_STYLE) as u32 & WS_SYSMENU.0 != 0 {
            STRIPPED.set(0);
            let _ = RemovePropW(h, NO_BUTTONS);
            return false;
        }
        redraw_frame(h);
        true
    }
}

fn buttons_on(h: HWND) {
    // SAFETY: as above, on a window that may be gone, which fails harmlessly
    unsafe {
        let style = GetWindowLongW(h, GWL_STYLE) as u32;
        if style != 0 {
            SetWindowLongW(h, GWL_STYLE, (style | WS_SYSMENU.0) as i32);
            redraw_frame(h);
            let _ = RemovePropW(h, NO_BUTTONS);
        }
    }
}

fn redraw_frame(h: HWND) {
    // SAFETY: a plain window call
    let _ = unsafe { SetWindowPos(h, None, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOOWNERZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED) };
}

fn freshen() {
    FRESH_UNTIL.set(Some(Instant::now() + FRESH_FOR));
}

fn freshen_front() {
    FRONT_FRESH_UNTIL.set(Some(Instant::now() + FRESH_FOR));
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
    // (the height Windows gives a title bar at this scale: 23 px at 100 %, which is all of it that shows of a maximised window)
    // SAFETY: a plain read
    let caption = unsafe { GetSystemMetricsForDpi(SM_CYCAPTION, dpi as u32) };
    read && top.y - frame.top >= caption - 1
}

/// How far Windows trusts a process (its integrity level); `None` when that cannot be read.
fn level(process: HANDLE) -> Option<u32> {
    let mut token = HANDLE::default();
    // (a label and its identifier fit well inside this, at a pointer's alignment)
    let mut buffer = [0u64; 16];
    let mut length = 0;
    // SAFETY: the buffer's size is passed with it, the identifier read lies inside it, and the token is closed again
    unsafe {
        OpenProcessToken(process, TOKEN_QUERY, &mut token).ok()?;
        let read = GetTokenInformation(token, TokenIntegrityLevel, Some(buffer.as_mut_ptr().cast()), size_of_val(&buffer) as u32, &mut length);
        let _ = CloseHandle(token);
        read.ok()?;
        let identifier = (*buffer.as_ptr().cast::<TOKEN_MANDATORY_LABEL>()).Label.Sid;
        let last = u32::from(*GetSidSubAuthorityCount(identifier)).checked_sub(1)?;
        Some(*GetSidSubAuthority(identifier, last))
    }
}

/// Whether the window gets no circles from here: rustyfiles' own, which draws them itself while this runs, and one run as
/// administrator while this program is not, which Windows lets nothing of ours reach (the circles over it would do nothing).
fn left_alone(h: HWND) -> bool {
    let mut id = 0u32;
    let mut name = [0u16; 512];
    let mut len = name.len() as u32;
    // SAFETY: the buffer has the length the call is told; the handle is closed again
    unsafe {
        GetWindowThreadProcessId(h, Some(&mut id));
        let Ok(process) = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, id) else { return true };
        let read = QueryFullProcessImageNameW(process, PROCESS_NAME_WIN32, windows::core::PWSTR(name.as_mut_ptr()), &mut len).is_ok();
        let theirs = level(process);
        let _ = CloseHandle(process);
        let own = read && String::from_utf16_lossy(&name[..len as usize]).to_lowercase().ends_with("\\rustyfiles.exe");
        own || level(GetCurrentProcess()).is_some_and(|ours| theirs.is_none_or(|theirs| theirs > ours))
    }
}

/// A window that floats over the others, cannot be made smaller or larger and draws its own top: picture-in-picture and the
/// like. Its controls come and go over what it shows, and Windows' word of where buttons would be is not where they are.
fn floating(h: HWND, frame: RECT) -> bool {
    // SAFETY: plain reads
    let (style, ex) = unsafe { (GetWindowLongW(h, GWL_STYLE) as u32, GetWindowLongW(h, GWL_EXSTYLE) as u32) };
    ex & WS_EX_TOPMOST.0 != 0 && style & (WS_MINIMIZEBOX.0 | WS_MAXIMIZEBOX.0) == 0 && !standard_title_bar(h, frame)
}

/// Whether the window has a "?" beside its close button, as many a properties dialog has. Windows' word of where the
/// buttons are takes in both, so only the window itself tells which part is close.
fn helps(h: HWND) -> bool {
    // SAFETY: plain reads
    let (style, ex) = unsafe { (GetWindowLongW(h, GWL_STYLE) as u32, GetWindowLongW(h, GWL_EXSTYLE) as u32) };
    ex & WS_EX_CONTEXTHELP.0 != 0 && style & (WS_MINIMIZEBOX.0 | WS_MAXIMIZEBOX.0) == 0
}

/// File Explorer's own window. Windows 10 draws its buttons over the program's area, and they can be switched off as a plain
/// title bar's can; it then answers for them, which Windows 11's Explorer, drawing its own, does not.
fn explorer(h: HWND) -> bool {
    let mut name = [0u16; 32];
    // SAFETY: the buffer's length is passed with it
    let n = unsafe { GetClassNameW(h, &mut name) }.max(0) as usize;
    String::from_utf16_lossy(&name[..n]) == "CabinetWClass"
}

/// The window's buttons as it tells them: looked for from the corner they usually stand in, then from the other one. A program in
/// a right-to-left language may put them on the left without marking its window as such (Chrome does). `None` when the window
/// does not answer (busy for a moment, or hung): what it said before still holds.
fn ask_buttons(h: HWND, frame: RECT) -> Option<Vec<Button>> {
    // SAFETY: a plain read
    let from_left = unsafe { GetWindowLongW(h, GWL_EXSTYLE) } as u32 & WS_EX_LAYOUTRTL.0 != 0;
    let found = ask_from(h, frame, from_left)?;
    if found.is_empty() { ask_from(h, frame, !from_left) } else { Some(found) }
}

/// Walks along the title bar from one corner and notes what the window answers.
fn ask_from(h: HWND, frame: RECT, from_left: bool) -> Option<Vec<Button>> {
    // SAFETY: plain reads of a window's state
    let dpi = unsafe { GetDpiForWindow(h) }.max(96) as i32;
    let px = |v: i32| v * dpi / 96;
    let y = frame.top + px(12);
    let step = px(3).max(2);
    let mut found: Vec<Button> = Vec::new();
    for i in 0..(px(200).min(frame.right - frame.left) / step) {
        let x = if from_left { frame.left + 2 + i * step } else { frame.right - 3 - i * step };
        // (one silence ends the asking: each costs a wait, and what was heard so far may be half a button)
        let Some(kind) = kind_of(hit(h, x, y)?) else { continue };
        let at = x - frame.left;
        match found.iter_mut().find(|b| b.kind == kind) {
            Some(b) => (b.left, b.right) = (b.left.min(at), b.right.max(at + step)),
            None => found.push(Button { kind, left: at, right: at + step, height: 0 }),
        }
    }
    for b in &mut found {
        let x = frame.left + (b.left + b.right) / 2;
        let mut height = px(24);
        while height < px(48) && kind_of(hit(h, x, frame.top + height)?) == Some(b.kind) {
            height += step;
        }
        // (back to the last row that is still the button: a step too far lay over what is under the title bar)
        while height > px(24) && kind_of(hit(h, x, frame.top + height - 1)?) != Some(b.kind) {
            height -= 1;
        }
        b.height = height;
    }
    Some(found)
}

/// Where Windows itself says an ordinary title bar's buttons are, for a window that answered nothing.
fn windows_buttons(h: HWND, frame: RECT) -> Vec<Button> {
    let (mut bounds, mut window) = (RECT::default(), RECT::default());
    // SAFETY: plain reads; `bounds` has the size the call is told
    let (style, read) = unsafe {
        (GetWindowLongW(h, GWL_STYLE) as u32, DwmGetWindowAttribute(h, DWMWA_CAPTION_BUTTON_BOUNDS, (&raw mut bounds).cast(), size_of::<RECT>() as u32).is_ok() && GetWindowRect(h, &mut window).is_ok())
    };
    // SAFETY: a plain read
    let from_left = unsafe { GetWindowLongW(h, GWL_EXSTYLE) } as u32 & WS_EX_LAYOUTRTL.0 != 0;
    // (of a window laid out right to left Windows gives the place counted from the window's right edge)
    if from_left {
        let across = window.right - window.left;
        (bounds.left, bounds.right) = (across - bounds.right, across - bounds.left);
    }
    let wide = bounds.right - bounds.left;
    let tall = bounds.bottom - bounds.top;
    // (down to the buttons' own foot: a maximised window has part of them above the screen, and their full height reached
    // past the title bar into the program's own area)
    let height = window.top + bounds.bottom - frame.top;
    if !read || style & WS_CAPTION.0 != WS_CAPTION.0 || style & WS_SYSMENU.0 == 0 || wide <= 0 || tall <= 0 || height <= 0 || wide > frame.right - frame.left {
        return Vec::new();
    }
    let left = window.left + bounds.left - frame.left;
    let mut kinds = if style & (WS_MINIMIZEBOX.0 | WS_MAXIMIZEBOX.0) == 0 { vec![Kind::Close] } else { vec![Kind::Minimise, Kind::Maximise, Kind::Close] };
    if from_left {
        kinds.reverse();
    }
    let each = wide / kinds.len() as i32;
    kinds.iter().enumerate().map(|(i, &kind)| Button { kind, left: left + i as i32 * each, right: left + (i as i32 + 1) * each, height }).collect()
}

/// The part of the title bar the overlay covers: the buttons, out to the window's own edge where they nearly reach it (a
/// program lights the whole of a button under the pointer, and a line of it showed beside the cover).
fn area_of(buttons: &[Button], frame: RECT, dpi: i32) -> Option<RECT> {
    let low = buttons.iter().map(|b| b.left).min()?;
    let high = buttons.iter().map(|b| b.right).max()?;
    let tall = buttons.iter().map(|b| b.height).max()?;
    let near = 12 * dpi / 96;
    let low = if low < near { 0 } else { low };
    let width = frame.right - frame.left;
    let high = if width - high < near { width } else { high };
    Some(RECT { left: frame.left + low, top: frame.top, right: frame.left + high, bottom: frame.top + tall })
}

/// The title bar's colour row by row, read just inward of the cover, so that the cover is drawn like the bar beside it and a
/// line along the window's top or under the bar runs on. Twelve columns, so that the bar shows between the letters of a long
/// title, which runs right up to the buttons. `None` when something else lies over the window there.
fn read_back(h: HWND, area: RECT, frame: RECT, dpi: i32) -> Option<Vec<u32>> {
    let at_left = area.left + area.right < frame.left + frame.right;
    let middle = (area.top + area.bottom) / 2;
    let at = |d: i32| if at_left { area.right + d * dpi / 96 } else { area.left - 1 - d * dpi / 96 };
    // (nearest first. Asking what is at a point costs the window a message: only at three, and what lies between them is taken)
    // SAFETY: a plain look-up of what is at a point
    let own = [2, 12, 24].map(|d| (d, unsafe { GetAncestor(WindowFromPoint(POINT { x: at(d), y: middle }), GA_ROOT) } == h));
    let reach = own.iter().take_while(|(_, own)| *own).last()?.0;
    let columns: Vec<i32> = (1..=12).map(|i| 2 * i).take_while(|&d| d <= reach).map(at).collect();
    let (low, high) = (*columns.iter().min()?, *columns.iter().max()?);
    let (wide, tall) = (high - low + 1, area.bottom - area.top);
    if tall <= 0 {
        return None;
    }
    let info = BITMAPINFO { bmiHeader: BITMAPINFOHEADER { biSize: size_of::<BITMAPINFOHEADER>() as u32, biWidth: wide, biHeight: -tall, biPlanes: 1, biBitCount: 32, ..Default::default() }, ..Default::default() };
    // SAFETY: a top-down 32 bit bitmap of wide by tall, read only inside those bounds, then released with its device contexts
    unsafe {
        let screen = GetDC(None);
        let dc = CreateCompatibleDC(Some(screen));
        let mut bits = std::ptr::null_mut();
        let mut rows = None;
        if let Ok(bitmap) = CreateDIBSection(Some(screen), &info, DIB_RGB_COLORS, &mut bits, None, 0) {
            let before = SelectObject(dc, bitmap.into());
            if BitBlt(dc, 0, 0, wide, tall, Some(screen), low, area.top, SRCCOPY).is_ok() {
                let _ = GdiFlush();
                let pixels = std::slice::from_raw_parts(bits.cast::<u32>(), (wide * tall) as usize);
                let samples: Vec<u32> = (0..tall).flat_map(|y| columns.iter().map(move |x| pixels[(y * wide + x - low) as usize] & 0x00ff_ffff)).collect();
                rows = Some(look::bar_rows(&samples, columns.len()));
            }
            SelectObject(dc, before);
            let _ = DeleteObject(bitmap.into());
        }
        let _ = DeleteDC(dc);
        ReleaseDC(None, screen);
        rows
    }
}

/// How many rows or columns of a window's edge its own border takes: a pixel at 100 %, two at 150 %.
fn border_of(dpi: i32) -> i32 {
    (dpi + 95) / 96
}

/// The circles for a set of buttons, side by side, in the places Windows has them: close at the window's outer corner (red),
/// then size (green), then hide (yellow), whichever side the program has its buttons on. They stand a gap apart, closer where
/// the buttons they cover leave less room, each at its own height. `area` is what the overlay covers (screen px).
fn spots_of(area: RECT, frame: RECT, buttons: &[Button], dpi: i32, look: &Look) -> Vec<Spot> {
    let px = |v: i32| v * dpi / 96;
    let tall = buttons.iter().map(|b| b.height).max().unwrap_or(0);
    let at_left = on_the_left(buttons, frame.right - frame.left);
    let kinds: Vec<Kind> = [Kind::Close, Kind::Maximise, Kind::Minimise].into_iter().filter(|k| buttons.iter().any(|b| b.kind == *k)).collect();
    // (as wide as chosen, but never taller than the cover less the window's border above and below)
    let radius = (look.size as f32 * dpi as f32 / 192.0).min((area.bottom - area.top - 2 * border_of(dpi)) as f32 / 2.0).max(1.0);
    let half = radius.round() as i32;
    // (the last circle, its own half and a little air stay inside the cover)
    let room = if at_left { area.right - frame.left } else { frame.right - area.left };
    let step = px(look.step()).min((room - px(18 + 2) - half) / (kinds.len() as i32 - 1).max(1)).max(2 * half);
    kinds
        .into_iter()
        .enumerate()
        .map(|(i, kind)| {
            let from_edge = px(18) + i as i32 * step;
            let x = if at_left { frame.left + from_edge } else { frame.right - from_edge };
            // (moved up or down by its own height, but never out of the cover, whose top row is left unpainted)
            let middle = frame.top + tall / 2 - area.top;
            let (highest, lowest) = (half + border_of(dpi), area.bottom - area.top - half);
            let y = (middle - px(look.lift[kind as usize])).clamp(highest.min(middle), lowest.max(middle));
            Spot { kind, x: x - area.left, y, radius, dead: false }
        })
        .collect()
}

fn spot_at(spots: &[Spot], x: i32, y: i32) -> Option<usize> {
    spots.iter().position(|s| (((x - s.x).pow(2) + (y - s.y).pow(2)) as f32) <= s.radius * s.radius)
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

/// Which of close, maximise and minimise the window does not offer.
fn not_offered(h: HWND) -> [bool; 3] {
    // SAFETY: a plain read
    let style = unsafe { GetWindowLongW(h, GWL_STYLE) } as u32;
    [false, style & WS_MAXIMIZEBOX.0 == 0, style & WS_MINIMIZEBOX.0 == 0]
}

/// Draws the circles into the overlay, over `area` (screen px), on the title bar's own colour.
fn draw(overlay: HWND, area: RECT, picture: &Picture, dpi: i32) {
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
            let thin = border_of(dpi);
            for y in 0..h {
                let back = picture.back.get(y as usize).or(picture.back.last()).copied().unwrap_or(0x00ff_ffff);
                for x in 0..w {
                    // (bare, the circles are painted on nothing: the colours are then already scaled by how much they cover)
                    let under_them = if picture.bare { 0 } else { back };
                    let mut solid = 0.0f32;
                    let mut rgb = [(under_them >> 16 & 0xff) as f32, (under_them >> 8 & 0xff) as f32, (under_them & 0xff) as f32];
                    for (i, b) in picture.spots.iter().enumerate() {
                        let (cx, cy) = (b.x as f32, b.y as f32);
                        let (dx, dy) = (x as f32 + 0.5 - cx, y as f32 + 0.5 - cy);
                        let cover = (b.radius + 0.5 - (dx * dx + dy * dy).sqrt()).clamp(0.0, 1.0);
                        if cover == 0.0 {
                            continue;
                        }
                        let mut chosen = if b.dead {
                            look::grey(picture.back.get(b.y.max(0) as usize).copied().unwrap_or(back))
                        } else {
                            picture.look.colours[b.kind as usize]
                        };
                        if picture.under == Some(i) && !b.dead {
                            chosen = look::darker(chosen);
                        }
                        let mut blend = |colour: u32, cover: f32| {
                            for (k, shift) in [16, 8, 0].into_iter().enumerate() {
                                rgb[k] += ((colour >> shift & 0xff) as f32 - rgb[k]) * cover;
                            }
                        };
                        blend(chosen, cover);
                        solid = solid.max(cover);
                        if picture.signs && !b.dead {
                            // (a sign is described for a circle 12 wide, and grows with it)
                            blend(look::ink(picture.look.colours[b.kind as usize]), picture.look.signs[b.kind as usize].coverage(dx, dy, b.radius / 6.0));
                        }
                    }
                    // (next to nothing is painted on the window's own border: it is seen, and the pointer is still taken)
                    // (and its top row: Windows 11 draws the border see-through, so no colour of ours matches it along the way)
                    let border = picture.edges.0 && x < thin || picture.edges.1 && x >= w - thin || y < thin;
                    let painted = (rgb[0] as u32) << 16 | (rgb[1] as u32) << 8 | rgb[2] as u32;
                    pixels[(y * w + x) as usize] = if picture.bare { ((solid * 255.0) as u32) << 24 | painted } else if border { 0x0100_0000 } else { 0xff00_0000 | painted };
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

fn topmost(h: HWND) -> bool {
    // SAFETY: a plain read
    unsafe { GetWindowLongW(h, GWL_EXSTYLE) as u32 & WS_EX_TOPMOST.0 != 0 }
}

/// Whether a window is there at `place` for the eye: shown, not one of our covers, and neither click-through nor all but
/// invisible (the Dock's corners of the screen are).
fn lies_over(h: HWND, place: RECT) -> bool {
    let meets = |r: RECT| r.left < place.right && place.left < r.right && r.top < place.bottom && place.top < r.bottom;
    let mut window = RECT::default();
    // SAFETY: plain reads into values of the sizes told
    unsafe {
        if !IsWindowVisible(h).as_bool() || IsIconic(h).as_bool() || GetWindowRect(h, &mut window).is_err() || !meets(window) {
            return false;
        }
        let mut name = [0u16; 32];
        let n = GetClassNameW(h, &mut name).max(0) as usize;
        let ex = GetWindowLongW(h, GWL_EXSTYLE) as u32;
        if LIGHTS.as_wide() == &name[..n] || ex & WS_EX_TRANSPARENT.0 != 0 {
            return false;
        }
        let (mut alpha, mut flags) = (0u8, LAYERED_WINDOW_ATTRIBUTES_FLAGS(0));
        if ex & WS_EX_LAYERED.0 != 0 && GetLayeredWindowAttributes(h, None, Some(&mut alpha), Some(&mut flags)).is_ok() && flags.0 & LWA_ALPHA.0 != 0 && alpha < 8 {
            return false;
        }
        let mut cloaked = 0u32;
        let _ = DwmGetWindowAttribute(h, DWMWA_CLOAKED, (&raw mut cloaked).cast(), size_of::<u32>() as u32);
        cloaked == 0 && frame_of(h).is_none_or(meets)
    }
}

/// Whether `w` belongs to `h`, and so stands above it.
fn owned_by(w: HWND, h: HWND) -> bool {
    // SAFETY: plain reads
    w != h && unsafe { GetAncestor(w, GA_ROOTOWNER) == h || GetWindow(w, GW_OWNER).is_ok_and(|owner| owner == h) }
}

/// Whether something lies over the place of a window's cover (`windows`: all of them, the uppermost first). `came`: the window
/// has just come to the front, and ordinary windows may still be listed above it: only what stays above a window brought forward
/// counts then, the topmost ones and its own.
fn covered(windows: &[HWND], h: HWND, place: RECT, came: bool) -> bool {
    windows.iter().take_while(|&&w| w != h).any(|&w| (!came || topmost(w) || owned_by(w, h)) && lies_over(w, place))
}

fn same_program(a: HWND, b: HWND) -> bool {
    let of = |h: HWND| {
        let mut process = 0u32;
        // SAFETY: a plain read into a number
        unsafe { GetWindowThreadProcessId(h, Some(&mut process)) };
        process
    };
    of(a) == of(b)
}

/// What says which covers are lifted above every ordinary window.
struct Raisers<'a> {
    /// All windows, the uppermost first.
    windows: &'a [HWND],
    /// The window the pointer is on, our covers looked through.
    under: Option<HWND>,
}

impl<'a> Raisers<'a> {
    /// (found in the list of windows: asking what is at a point costs the window there a message, and waits while it is busy)
    fn now(windows: &'a [HWND]) -> Self {
        let mut at = POINT::default();
        // SAFETY: a plain read
        let _ = unsafe { GetCursorPos(&mut at) };
        let point = RECT { left: at.x, top: at.y, right: at.x + 1, bottom: at.y + 1 };
        Self { windows, under: windows.iter().copied().find(|&w| lies_over(w, point)) }
    }

    /// Whether the cover of `h`, standing at `place`, is lifted: a click may raise `h` over it at any moment, and nothing lies
    /// over the place. A program that raises itself at a click (Chrome does at each) came over its cover until the next look,
    /// and its own buttons showed for that moment.
    fn lifts(&self, h: HWND, place: RECT) -> bool {
        // (read afresh for each cover: a window may have come forward since the look began)
        let (front, came) = front_now();
        let came = came && h == front;
        // (a window in front that reaches the place would be shown under this cover: the front one, or one about to be. Not so
        // for a window the front one owns, which stands above it)
        if h != front && !owned_by(h, front) && may_have_buttons(front) && lies_over(front, place) {
            return false;
        }
        // (a click lands on the pointer's window: this one, one it owns, or a menu or a tip of its program beside its buttons)
        let near = self.under.is_some_and(|u| u == h || owned_by(u, h) || h == front && same_program(u, h) && !lies_over(u, place));
        (came || near) && !covered(self.windows, h, place, came)
    }
}

fn came_forward(h: HWND) {
    LAST_FRONT.set(h.0 as isize);
    CAME.set(Some((h.0 as isize, Instant::now() + CAME_FOR)));
}

/// Notes a window that came to the front, which may be seen here before Windows tells of it.
fn notice_front() {
    // SAFETY: a plain read
    let front = unsafe { GetForegroundWindow() };
    if !front.0.is_null() && front.0 as isize != LAST_FRONT.get() {
        came_forward(front);
    }
}

/// The window in front, and whether it came there a moment ago. Then it is the one told of, which Windows may not yet name as in
/// front when asked.
fn front_now() -> (HWND, bool) {
    match CAME.get().filter(|&(_, until)| Instant::now() < until) {
        Some((h, _)) => (HWND(h as *mut _), true),
        // SAFETY: a plain read
        None => (unsafe { GetForegroundWindow() }, false),
    }
}

/// Puts the lifted covers, and that of the window in front, at the level each belongs at. Asks no window anything and needs
/// nothing a look holds, so that a switch from one window to another is followed at once.
fn settle(windows: &[HWND], raisers: &Raisers) {
    notice_front();
    let front = front_now().0;
    let Ok(mut places) = PLACES.with(|places| places.try_borrow().map(|p| p.iter().map(|(&h, &(o, place))| (HWND(h as *mut _), HWND(o as *mut _), place)).collect::<Vec<_>>())) else { return };
    // (the front one's last, so that its cover ends up uppermost)
    places.sort_by_key(|&(h, ..)| h == front);
    for (h, overlay, place) in places {
        if (h == front || topmost(overlay)) && windows.contains(&h) && may_have_buttons(h) {
            stack(overlay, h, raisers.lifts(h, place));
        }
    }
}

fn all_windows() -> Vec<HWND> {
    let mut windows: Vec<HWND> = Vec::new();
    // SAFETY: the vector outlives the enumeration, which calls back on this thread
    let _ = unsafe { EnumWindows(Some(collect), LPARAM((&raw mut windows) as isize)) };
    windows
}

fn forget_place(h: HWND) {
    PLACES.with(|places| {
        if let Ok(mut places) = places.try_borrow_mut() {
            places.remove(&(h.0 as isize));
        }
    });
}

/// Keeps the overlay over its window: right above it, so that what covers the window covers the circles too, or `lifted` above
/// every ordinary window. A window that is always on top keeps its cover right above it in any case.
fn stack(overlay: HWND, target: HWND, lifted: bool) {
    // SAFETY: plain window calls on live handles
    unsafe {
        let shown = IsWindowVisible(overlay).as_bool();
        let place = |after: Option<HWND>| {
            let order = if after.is_some() { SET_WINDOW_POS_FLAGS(0) } else { SWP_NOZORDER };
            let _ = SetWindowPos(overlay, after, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_SHOWWINDOW | order);
        };
        let (was, high) = (topmost(overlay), topmost(target));
        if lifted && !high {
            if !was {
                place(Some(HWND_TOPMOST));
            } else if !shown {
                place(None);
            }
            return;
        }
        let above = GetWindow(target, GW_HWNDPREV).ok().filter(|h| !h.0.is_null());
        if above == Some(overlay) && was == high {
            // (already in place; a new or hidden one there still has to be shown)
            if !shown {
                place(None);
            }
            return;
        }
        place(Some(match above.filter(|&a| a != overlay && topmost(a) == high) {
            Some(a) => a,
            // (the uppermost of its own kind: HWND_NOTOPMOST brings a lifted cover down to there)
            None if high => HWND_TOPMOST,
            None if was => HWND_NOTOPMOST,
            None => HWND_TOP,
        }));
    }
}

/// Draws the cover of a window standing at `frame` where it belongs, or moves it there when nothing in it changed.
fn paint(l: &mut Lights, area: RECT, frame: RECT, dpi: i32) {
    let mut pointer = POINT::default();
    // SAFETY: plain read
    let _ = unsafe { GetCursorPos(&mut pointer) };
    let look = LOOK.get();
    l.spots = spots_of(area, frame, &l.buttons, dpi, &look);
    for spot in &mut l.spots {
        spot.dead = l.dead[spot.kind as usize];
    }
    let (x, y) = (pointer.x - area.left, pointer.y - area.top);
    let under = spot_at(&l.spots, x, y);
    // (on this cover, not on one that lies behind what the pointer is on)
    let near = 4 * dpi / 96 + l.spots.iter().map(|s| s.radius.round() as i32).max().unwrap_or(0);
    let among = l.spots.iter().map(|s| s.x).min().is_some_and(|low| x >= low - near)
        && l.spots.iter().map(|s| s.x).max().is_some_and(|high| x <= high + near)
        && l.spots.iter().map(|s| s.y).min().is_some_and(|low| y >= low - near)
        && l.spots.iter().map(|s| s.y).max().is_some_and(|high| y <= high + near);
    // SAFETY: a plain look-up of what is at a point
    let signs = among && unsafe { WindowFromPoint(pointer) } == l.overlay;
    let edges = (area.left <= frame.left, area.right >= frame.right);
    let picture = Picture { size: (area.right - area.left, area.bottom - area.top), spots: l.spots.clone(), back: l.back.clone(), look, under, signs, edges, bare: l.bare };
    if l.drawn.as_ref() != Some(&picture) {
        draw(l.overlay, area, &picture, dpi);
        l.drawn = Some(picture);
    } else if l.at != (area.left, area.top) {
        // SAFETY: our own window
        let _ = unsafe { SetWindowPos(l.overlay, None, area.left, area.top, 0, 0, SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE) };
    }
    l.at = (area.left, area.top);
}

/// Whether the buttons stand at the window's left corner: their middle is left of its middle. (Where each begins does not tell:
/// in a narrow window the buttons at the right reach past the middle, and their circles were drawn off the cover.)
fn on_the_left(buttons: &[Button], width: i32) -> bool {
    let low = buttons.iter().map(|b| b.left).min().unwrap_or(0);
    let high = buttons.iter().map(|b| b.right).max().unwrap_or(0);
    low + high < width
}

/// A window whose size changed keeps its buttons the same distance from their corner, until it is asked again.
fn resize(l: &mut Lights, size: (i32, i32)) {
    if l.size == size {
        return;
    }
    if !on_the_left(&l.buttons, l.size.0) {
        let wider = size.0 - l.size.0;
        for b in &mut l.buttons {
            (b.left, b.right) = (b.left + wider, b.right + wider);
        }
    }
    // (a title bar may be of another height or colour at another size)
    (l.size, l.read) = (size, None);
}

/// The window moved or changed size: its cover goes with it at once.
fn follow(h: HWND) {
    ALL.with(|all| {
        // (busy: a look is under way, and places it)
        let Ok(mut all) = all.try_borrow_mut() else { return };
        let Some(l) = all.get_mut(&(h.0 as isize)) else { return };
        let mut window = RECT::default();
        // SAFETY: plain reads
        let (read, dpi) = unsafe { (GetWindowRect(h, &mut window).is_ok(), GetDpiForWindow(h).max(96) as i32) };
        // SAFETY: a plain read
        if !read || unsafe { IsIconic(h) }.as_bool() {
            return;
        }
        // (the window's own rectangle is the fresh one while it is moved or resized: what Windows says of the visible part can
        // lag a step behind it, and the circles lagged with it. The borders between the two change with maximising and scale)
        // SAFETY: a plain read
        let shape = (unsafe { IsZoomed(h) }.as_bool(), dpi);
        let frame = if shape == l.shape {
            RECT { left: window.left + l.insets.left, top: window.top + l.insets.top, right: window.right - l.insets.right, bottom: window.bottom - l.insets.bottom }
        } else {
            let Some(frame) = frame_of(h) else { return };
            let insets = RECT { left: frame.left - window.left, top: frame.top - window.top, right: window.right - frame.right, bottom: window.bottom - frame.bottom };
            // (kept for the next step of the move, unless the two were read on either side of it)
            if [insets.left, insets.top, insets.right, insets.bottom].iter().all(|v| (0..=16 * dpi / 96).contains(v)) {
                (l.shape, l.insets) = (shape, insets);
            }
            frame
        };
        resize(l, (frame.right - frame.left, frame.bottom - frame.top));
        if let Some(area) = area_of(&l.buttons, frame, dpi) {
            paint(l, area, frame, dpi);
        }
    });
}

fn hide(h: HWND) {
    forget_place(h);
    ALL.with(|all| {
        let Ok(mut all) = all.try_borrow_mut() else { return };
        if let Some(l) = all.get_mut(&(h.0 as isize)) {
            // SAFETY: our own window
            let _ = unsafe { ShowWindow(l.overlay, SW_HIDE) };
            l.drawn = None;
        }
    });
}

/// Whether the window's user still has hold of it (the word that they let go can be missed).
fn still_moving(h: HWND) -> bool {
    let mut info = GUITHREADINFO { cbSize: size_of::<GUITHREADINFO>() as u32, ..Default::default() };
    // SAFETY: plain reads; `info` states its own size
    unsafe { IsWindow(Some(h)).as_bool() && GetGUIThreadInfo(GetWindowThreadProcessId(h, None), &mut info).is_ok() && info.flags.0 & GUI_INMOVESIZE.0 != 0 }
}

fn look() {
    // (while a window is being moved nothing else is done: asking and reading would hold the cover back)
    let moving = MOVING.get();
    if moving != 0 {
        let h = HWND(moving as *mut _);
        if still_moving(h) {
            follow(h);
            return;
        }
        end_move();
    }
    // (with no move under way no window is left without its buttons)
    if STRIPPED.get() != 0 {
        end_move();
    }
    let windows = all_windows();
    // (first of all: the covers that are lifted come down where the cause is gone, and the window in front has its own put over
    // it, which a click may just have raised)
    let raisers = Raisers::now(&windows);
    settle(&windows, &raisers);
    let mut pointer = POINT::default();
    // SAFETY: plain reads
    let (_, front) = unsafe { (GetCursorPos(&mut pointer), GetForegroundWindow()) };
    // (a click may change a tab or a page, and its colour with it)
    // SAFETY: a plain read of the mouse buttons
    let buttons = [VK_LBUTTON, VK_RBUTTON].map(|b| unsafe { GetAsyncKeyState(b.0 as i32) });
    if buttons.iter().any(|&b| b != 0) {
        freshen_front();
    }
    // (a press is often the start of a drag. A program pressed on its title bar answers late or not at all until the mouse
    // moves, and asking or reading it then held the circles back: while a button is down, nothing known is asked or read again)
    let held = buttons.iter().any(|&b| b < 0);
    let lasts = |until: Option<Instant>| until.is_some_and(|until| Instant::now() < until);
    let (fresh, front_fresh) = (lasts(FRESH_UNTIL.get()), lasts(FRONT_FRESH_UNTIL.get()));
    ALL.with(|all| {
        let Ok(mut all) = all.try_borrow_mut() else { return };
        all.values_mut().for_each(|l| l.seen = false);
        take_reads(&mut all);
        // (asking a window costs a few dozen messages: a few windows a look, the rest in the next ones)
        let mut may_ask = 3;
        for &h in &windows {
            // SAFETY: a read of the window's class; our own windows are left out
            let ours = unsafe {
                let mut name = [0u16; 64];
                let n = GetClassNameW(h, &mut name).max(0) as usize;
                [CONTROL, LIGHTS, settings::CLASS].iter().any(|own| own.as_wide() == &name[..n])
            };
            if ours || !may_have_buttons(h) {
                continue;
            }
            let Some(frame) = frame_of(h) else { continue };
            let size = (frame.right - frame.left, frame.bottom - frame.top);
            // (a short message box is some 120 wide)
            if size.0 < 100 || size.1 < 80 {
                continue;
            }
            let mut window = RECT::default();
            // SAFETY: plain reads
            let (read, dpi) = unsafe { (GetWindowRect(h, &mut window).is_ok(), GetDpiForWindow(h).max(96) as i32) };
            if !read {
                continue;
            }
            let insets = RECT { left: frame.left - window.left, top: frame.top - window.top, right: window.right - frame.right, bottom: window.bottom - frame.bottom };
            let key = h.0 as isize;
            if may_ask > 0 && all.get(&key).is_none_or(|l| !held && (l.asked_size != size || l.asked.elapsed() >= ASK_AGAIN)) {
                may_ask -= 1;
                // (the buttons, and whether Windows draws them. `None`: the window did not answer, and keeps what it had)
                let told = if left_alone(h) || floating(h, frame) {
                    Some((Vec::new(), false))
                } else {
                    // (where Windows draws the title bar, its word comes first: the window's own answers there are narrower than
                    // the buttons drawn, and the outermost one stayed in sight. Not beside a "?": see `helps`)
                    let (standard, help) = (standard_title_bar(h, frame), helps(h));
                    let mut buttons = if standard && !help { windows_buttons(h, frame) } else { Vec::new() };
                    let mut native = !buttons.is_empty();
                    let mut answered = true;
                    if buttons.is_empty() {
                        match ask_buttons(h, frame) {
                            Some(found) => {
                                native = (standard && help || explorer(h)) && !found.is_empty();
                                buttons = found;
                            }
                            None => answered = false,
                        }
                    }
                    // (Windows' own word for a window that tells nothing. Not in place of what a window told before and is too
                    // busy to tell again: the two differ by some px, so the cover jumped, and buttons that could be switched off
                    // for a move were taken for ones that could not)
                    if buttons.is_empty() && !help && (answered || all.get(&key).is_none_or(|l| l.buttons.is_empty())) {
                        buttons = windows_buttons(h, frame);
                    }
                    (answered || !buttons.is_empty()).then_some((buttons, native))
                };
                if let Some(l) = all.get_mut(&key) {
                    (l.dead, l.asked, l.asked_size) = (not_offered(h), Instant::now(), size);
                    // (kept ones are moved with the window's size by `resize` below)
                    if let Some((buttons, native)) = told {
                        (l.buttons, l.native, l.size) = (buttons, native, size);
                    }
                } else {
                    let (buttons, native) = told.unwrap_or_default();
                    let Some(overlay) = new_overlay() else { continue };
                    // SAFETY: a read of the system's window colour, for a title bar that has not been seen yet
                    let plain = unsafe { GetSysColor(COLOR_WINDOW) };
                    let plain = (plain & 0xff) << 16 | (plain & 0xff00) | (plain >> 16 & 0xff);
                    all.insert(key, Lights { overlay, spots: Vec::new(), pressed: None, held: None, buttons, dead: not_offered(h), asked: Instant::now(), asked_size: size, size, insets, shape: (false, dpi), back: vec![plain], read: None, unread: true, reading: false, drawn: None, native, bare: false, at: (0, 0), seen: true });
                }
            }
            let Some(l) = all.get_mut(&key) else { continue };
            (l.seen, l.bare) = (true, false);
            // SAFETY: a plain read
            (l.insets, l.shape) = (insets, (unsafe { IsZoomed(h) }.as_bool(), dpi));
            resize(l, size);
            let Some(area) = area_of(&l.buttons, frame, dpi) else {
                // SAFETY: our own window
                let _ = unsafe { ShowWindow(l.overlay, SW_HIDE) };
                l.drawn = None;
                forget_place(h);
                continue;
            };
            PLACES.with(|places| {
                if let Ok(mut places) = places.try_borrow_mut() {
                    places.insert(key, (l.overlay.0 as isize, area));
                }
            });
            stack(l.overlay, h, raisers.lifts(h, area));
            // (not while the pointer is on what stands right beside the cover: that lights up, and the cover would copy it)
            let beside = 48 * dpi / 96;
            let pointed = pointer.y >= area.top && pointer.y < area.bottom && (pointer.x >= area.right && pointer.x < area.right + beside || pointer.x < area.left && pointer.x >= area.left - beside);
            let again = match h == front {
                _ if fresh => Duration::ZERO,
                true if front_fresh => Duration::ZERO,
                true => FRONT_AGAIN,
                false => READ_AGAIN,
            };
            if !pointed && !l.reading && l.read.is_none_or(|at| !held && at.elapsed() >= again) {
                // (a new cover's first look is taken here and now: shown in a colour not yet looked at, it was a box for a
                // moment. Every later one is the reader's work)
                if l.unread {
                    if let Some(back) = read_back(h, area, frame, dpi) {
                        (l.back, l.unread) = (back, false);
                    }
                } else {
                    l.reading = READER.with_borrow(|reader| reader.as_ref().is_some_and(|(ask, _)| ask.send(Read { window: key, area, frame, dpi }).is_ok()));
                }
                // (also when something lay over it: asking where it shows costs the other programs a message a time)
                l.read = Some(Instant::now());
            }
            paint(l, area, frame, dpi);
        }
        all.retain(|&key, l| {
            if !l.seen {
                forget_place(HWND(key as *mut _));
                // SAFETY: our own window, on the thread that made it
                let _ = unsafe { DestroyWindow(l.overlay) };
            }
            l.seen
        });
    });
}
