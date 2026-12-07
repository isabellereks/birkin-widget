// No console window alongside the bag in release builds.
#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

fn main() {
    birkin_lib::run()
}
