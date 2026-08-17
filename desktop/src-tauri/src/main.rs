// Prevents an extra console window on Windows in release builds (debug keeps
// it for log visibility).
#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

fn main() {
    lifescale_desktop_lib::run();
}
