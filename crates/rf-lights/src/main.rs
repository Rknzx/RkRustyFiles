//! Traffic Lights: a rustyfiles add-on. Red, green and yellow circles, close together, stand in place of every window's close,
//! size and minimise buttons, each on the side of the others where Windows has it. Nothing is put into another program: each
//! set is a window of ours lying just above the program's window, covering its buttons, and a click on a circle asks the window
//! to do what its button would.
//!
//! Where a window's buttons are is asked of the window itself (`WM_NCHITTEST`), which programs with title bars of their own answer
//! too. A window that does not say (some draw their buttons as plain content) gets no circles. rustyfiles' own windows are left
//! alone: rustyfiles draws the circles itself while this runs, so they are part of its window.
//!
//! Opening the add-on shows its window (`settings.rs`): a switch, the colour of each circle, and dark or light. The circles themselves are drawn by
//! the same program started with `--start`, which also is what runs at sign-in.
#![windows_subsystem = "windows"]

#[cfg(windows)]
mod colours;
#[cfg(windows)]
mod settings;
#[cfg(windows)]
mod win;

fn main() {
    #[cfg(windows)]
    win::run();
}
