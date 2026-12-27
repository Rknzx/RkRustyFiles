//! Traffic Lights: a rustyfiles add-on. Red, yellow and green circles, close together as on a Mac, stand in place of every
//! window's close, minimise and maximise buttons. Nothing is put into another program: each set is a window of ours lying just above
//! the program's window, covering its buttons, and a click on a circle asks the window to do what its button would.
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
