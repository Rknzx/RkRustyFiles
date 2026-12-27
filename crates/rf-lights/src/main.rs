//! Traffic Lights: a rustyfiles add-on. Red, yellow and green circles are drawn over every window's close, minimise and maximise
//! buttons. Nothing is put into another program: each set is a window of ours lying just above the program's window, which the mouse
//! goes through, so the program's own buttons still take the click, where they always were.
//!
//! Where a window's buttons are is asked of the window itself (`WM_NCHITTEST`), which programs with title bars of their own answer
//! too. A window that does not say (some draw their buttons as plain content) gets no circles.
//!
//! Opening the add-on turns it on (and at sign-in); opening it again turns it off.
#![windows_subsystem = "windows"]

#[cfg(windows)]
mod win;

fn main() {
    #[cfg(windows)]
    win::run();
}
