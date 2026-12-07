//! The Windows shell around the bag: a transparent, click-through window,
//! the tray menu, settings, and the files dropped into the bag.

mod store;

use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Mutex, MutexGuard};
use std::time::Duration;
use store::BagStore;
use tauri::menu::{CheckMenuItem, IsMenuItem, Menu, MenuItem, PredefinedMenuItem, Submenu};
use tauri::tray::{TrayIcon, TrayIconBuilder};
use tauri::{
    AppHandle, DragDropEvent, Emitter, LogicalSize, Manager, PhysicalPosition, PhysicalSize, WebviewWindow, Window,
    WindowEvent, Wry,
};
use tauri_plugin_autostart::{MacosLauncher, ManagerExt as _};
use tauri_plugin_dialog::{DialogExt, MessageDialogKind};
use tauri_plugin_opener::OpenerExt;

/// Colours, leathers, hardware and bags, exported from the Mac app.
const CATALOG: &str = include_str!("../../public/catalog.json");
const WINDOW: (f64, f64) = (500.0, 480.0);

#[derive(Clone, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
struct Settings {
    style: String,
    leather: String,
    texture: String,
    hardware: String,
    always_on_top: bool,
    idle_float: bool,
    /// Centre of the window on screen, in physical pixels.
    centre: Option<(i32, i32)>,
}

impl Default for Settings {
    fn default() -> Self {
        Settings {
            style: "birkin30".into(),
            leather: catalog()["defaultLeather"].as_str().unwrap_or("noir").into(),
            texture: "togo".into(),
            hardware: "gold".into(),
            always_on_top: false,
            idle_float: true,
            centre: None,
        }
    }
}

struct State {
    settings: Settings,
    store: BagStore,
    tray: Option<TrayIcon>,
    settings_path: PathBuf,
}

struct Shared(Mutex<State>);
static DIRTY: AtomicBool = AtomicBool::new(false);

fn catalog() -> Value {
    serde_json::from_str(CATALOG).expect("catalog.json is valid")
}

fn lock(app: &AppHandle) -> MutexGuard<'_, State> {
    // A poisoned lock still holds usable state; carry on with it.
    app.state::<Shared>().inner().0.lock().unwrap_or_else(|e| e.into_inner())
}

fn save_settings(state: &State) {
    if let Ok(data) = serde_json::to_vec_pretty(&state.settings) {
        let tmp = state.settings_path.with_extension("json.tmp");
        if std::fs::write(&tmp, data).is_ok() {
            let _ = std::fs::rename(&tmp, &state.settings_path);
        }
    }
}

fn ids(list: &str) -> Vec<(String, String)> {
    catalog()[list]
        .as_array()
        .map(|a| {
            a.iter()
                .map(|v| (v["id"].as_str().unwrap_or_default().to_string(), v["name"].as_str().unwrap_or_default().to_string()))
                .collect()
        })
        .unwrap_or_default()
}

fn screen_scale(style: &str) -> f64 {
    catalog()["styles"]
        .as_array()
        .and_then(|a| a.iter().find(|s| s["id"] == style))
        .and_then(|s| s["screenScale"].as_f64())
        .unwrap_or(1.0)
}

// MARK: - Commands

#[derive(Clone, Serialize)]
#[serde(rename_all = "camelCase")]
struct Snapshot {
    settings: Settings,
    count: usize,
}

#[tauri::command]
fn get_state(app: AppHandle) -> Snapshot {
    let s = lock(&app);
    Snapshot { settings: s.settings.clone(), count: s.store.items.len() }
}

#[derive(Serialize)]
struct Frame {
    /// Pointer relative to the window's content, in physical pixels.
    cursor: Option<(f64, f64)>,
    /// Window position on screen, in physical pixels.
    origin: (i32, i32),
    scale: f64,
}

#[tauri::command]
fn frame(window: Window) -> Frame {
    let origin = window.inner_position().unwrap_or_default();
    let cursor = window.cursor_position().ok().map(|c| (c.x - origin.x as f64, c.y - origin.y as f64));
    Frame { cursor, origin: (origin.x, origin.y), scale: window.scale_factor().unwrap_or(1.0) }
}

/// The window only takes the pointer where the bag is drawn.
#[tauri::command]
fn set_passthrough(window: Window, ignore: bool) {
    let _ = window.set_ignore_cursor_events(ignore);
}

#[tauri::command]
fn start_drag(window: Window) {
    let _ = window.start_dragging();
}

#[tauri::command]
fn open_bag(app: AppHandle) {
    let folder = lock(&app).store.folder.clone();
    let _ = app.opener().open_path(folder.to_string_lossy(), None::<&str>);
}

#[tauri::command]
fn show_menu(app: AppHandle, window: Window) {
    if let Ok(menu) = build_menu(&app) {
        let _ = window.popup_menu(&menu);
    }
}

/// Shown once the first frame is drawn, so it never flashes empty.
#[tauri::command]
fn ready(window: Window) {
    let _ = window.show();
}

// MARK: - Window

fn bag_window(app: &AppHandle) -> Option<WebviewWindow> {
    app.get_webview_window("bag")
}

/// Sizes the window for the bag, keeping it centred where it was.
fn fit_window(app: &AppHandle, keep_centre: bool) {
    let Some(window) = bag_window(app) else { return };
    let (style, saved) = {
        let s = lock(app);
        (s.settings.style.clone(), s.settings.centre)
    };
    let k = screen_scale(&style);
    let scale = window.scale_factor().unwrap_or(1.0);
    let size: PhysicalSize<i32> = LogicalSize::new(WINDOW.0 * k, WINDOW.1 * k).to_physical(scale);
    let centre = if keep_centre {
        let pos = window.outer_position().unwrap_or_default();
        let old = window.outer_size().unwrap_or_default();
        Some((pos.x + old.width as i32 / 2, pos.y + old.height as i32 / 2))
    } else {
        saved.filter(|c| on_screen(&window, *c))
    };
    let _ = window.set_size(size);
    let centre = centre.unwrap_or_else(|| default_centre(&window, size));
    let _ = window.set_position(PhysicalPosition::new(centre.0 - size.width / 2, centre.1 - size.height / 2));
}

fn on_screen(window: &WebviewWindow, (x, y): (i32, i32)) -> bool {
    window.available_monitors().unwrap_or_default().iter().any(|m| {
        let (p, s) = (m.position(), m.size());
        x >= p.x && y >= p.y && x < p.x + s.width as i32 && y < p.y + s.height as i32
    })
}

/// Lower right of the main screen, clear of the taskbar.
fn default_centre(window: &WebviewWindow, size: PhysicalSize<i32>) -> (i32, i32) {
    match window.primary_monitor().ok().flatten() {
        Some(m) => {
            let area = m.work_area();
            (
                area.position.x + area.size.width as i32 - size.width / 2 - 40,
                area.position.y + area.size.height as i32 - size.height / 2 - 20,
            )
        }
        None => (size.width / 2 + 40, size.height / 2 + 40),
    }
}

fn bring_here(app: &AppHandle) {
    let Some(window) = bag_window(app) else { return };
    let size = window.outer_size().unwrap_or_default();
    if let Ok(c) = window.cursor_position() {
        let _ = window.set_position(PhysicalPosition::new(
            c.x as i32 - size.width as i32 / 2,
            c.y as i32 - (size.height as f64 * 0.6) as i32,
        ));
    }
    let _ = window.show();
    let _ = app.emit("tap", ());
}

// MARK: - Tray menu

fn build_menu(app: &AppHandle) -> tauri::Result<Menu<Wry>> {
    let (settings, items) = {
        let s = lock(app);
        (s.settings.clone(), s.store.items.clone())
    };
    let count = match items.len() {
        0 => "Empty".to_string(),
        1 => "1 thing inside".to_string(),
        n => format!("{n} things inside"),
    };
    let sep = || PredefinedMenuItem::separator(app);

    let choice = |title: &str, prefix: &str, list: Vec<(String, String)>, current: &str| -> tauri::Result<Submenu<Wry>> {
        let entries = list
            .iter()
            .map(|(id, name)| CheckMenuItem::with_id(app, format!("{prefix}:{id}"), name, true, id == current, None::<&str>))
            .collect::<tauri::Result<Vec<_>>>()?;
        let refs: Vec<&dyn IsMenuItem<Wry>> = entries.iter().map(|e| e as &dyn IsMenuItem<Wry>).collect();
        Submenu::with_items(app, title, true, &refs)
    };

    let textures: Vec<(String, String)> = catalog()["textures"]
        .as_array()
        .map(|a| {
            a.iter()
                .map(|t| {
                    let id = t["id"].as_str().unwrap_or_default().to_string();
                    let name = format!("{} — {}", t["name"].as_str().unwrap_or_default(), t["subtitle"].as_str().unwrap_or_default());
                    (id, name)
                })
                .collect()
        })
        .unwrap_or_default();

    // Most recent first, a screenful at most.
    let take_items = items
        .iter()
        .rev()
        .take(20)
        .map(|i| MenuItem::with_id(app, format!("take:{}", i.id), &i.name, true, None::<&str>))
        .collect::<tauri::Result<Vec<_>>>()?;
    let mut take_refs: Vec<&dyn IsMenuItem<Wry>> = take_items.iter().map(|e| e as &dyn IsMenuItem<Wry>).collect();
    let take_sep = sep()?;
    let take_all = MenuItem::with_id(app, "takeall", "Take everything out", !items.is_empty(), None::<&str>)?;
    if !take_refs.is_empty() {
        take_refs.push(&take_sep);
    }
    take_refs.push(&take_all);
    let take = Submenu::with_items(app, "Take out", !items.is_empty(), &take_refs)?;

    let login = app.autolaunch().is_enabled().unwrap_or(false);
    Menu::with_items(
        app,
        &[
            &MenuItem::with_id(app, "count", count, false, None::<&str>)?,
            &MenuItem::with_id(app, "open", "Open bag", true, None::<&str>)?,
            &take,
            &sep()?,
            &choice("Bag", "style", ids("styles"), &settings.style)?,
            &choice("Colour", "leather", ids("leathers"), &settings.leather)?,
            &choice("Leather", "texture", textures, &settings.texture)?,
            &choice("Hardware", "hardware", ids("hardware"), &settings.hardware)?,
            &sep()?,
            &CheckMenuItem::with_id(app, "float", "Float when idle", true, settings.idle_float, None::<&str>)?,
            &CheckMenuItem::with_id(app, "ontop", "Always on top", true, settings.always_on_top, None::<&str>)?,
            &CheckMenuItem::with_id(app, "login", "Start at login", true, login, None::<&str>)?,
            &MenuItem::with_id(app, "here", "Bring here", true, None::<&str>)?,
            &sep()?,
            &MenuItem::with_id(app, "quit", "Quit Birkin", true, None::<&str>)?,
        ],
    )
}

fn refresh(app: &AppHandle) {
    if let Ok(menu) = build_menu(app) {
        let s = lock(app);
        if let Some(tray) = &s.tray {
            let _ = tray.set_menu(Some(menu));
        }
        let snapshot = Snapshot { settings: s.settings.clone(), count: s.store.items.len() };
        drop(s);
        let _ = app.emit("state", snapshot);
    }
}

fn warn(app: &AppHandle, title: &str, errors: Vec<String>) {
    if errors.is_empty() {
        return;
    }
    let text = errors.iter().take(3).cloned().collect::<Vec<_>>().join("\n");
    app.dialog().message(text).title(title).kind(MessageDialogKind::Warning).show(|_| {});
}

fn handle_menu(app: &AppHandle, id: &str) {
    let (key, value) = id.split_once(':').unwrap_or((id, ""));
    let known = |list: &str| catalog()[list].as_array().is_some_and(|a| a.iter().any(|v| v["id"] == value));
    match key {
        "style" if known("styles") => {
            lock(app).settings.style = value.into();
            fit_window(app, true);
        }
        "leather" if known("leathers") => lock(app).settings.leather = value.into(),
        "texture" if known("textures") => lock(app).settings.texture = value.into(),
        "hardware" if known("hardware") => lock(app).settings.hardware = value.into(),
        "float" => {
            let mut s = lock(app);
            s.settings.idle_float = !s.settings.idle_float;
        }
        "ontop" => {
            let on = {
                let mut s = lock(app);
                s.settings.always_on_top = !s.settings.always_on_top;
                s.settings.always_on_top
            };
            if let Some(w) = bag_window(app) {
                let _ = w.set_always_on_top(on);
            }
        }
        "login" => {
            let auto = app.autolaunch();
            let _ = if auto.is_enabled().unwrap_or(false) { auto.disable() } else { auto.enable() };
        }
        "open" => open_bag(app.clone()),
        "take" => {
            let result = lock(app).store.take_out(value);
            if let Err(e) = result {
                warn(app, "Couldn’t take that out", vec![e.to_string()]);
            }
        }
        "takeall" => {
            let errors = lock(app).store.take_out_all();
            warn(app, "Couldn’t take everything out", errors);
        }
        "here" => bring_here(app),
        "quit" => {
            save_settings(&lock(app));
            app.exit(0);
            return;
        }
        _ => return,
    }
    save_settings(&lock(app));
    refresh(app);
}

// MARK: - App

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    tauri::Builder::default()
        .plugin(tauri_plugin_single_instance::init(|app, _, _| bring_here(app)))
        .plugin(tauri_plugin_autostart::init(MacosLauncher::LaunchAgent, None))
        .plugin(tauri_plugin_dialog::init())
        .plugin(tauri_plugin_opener::init())
        .invoke_handler(tauri::generate_handler![get_state, frame, set_passthrough, start_drag, open_bag, show_menu, ready])
        .on_menu_event(|app, event| handle_menu(app, event.id().as_ref()))
        .on_window_event(|window, event| match event {
            WindowEvent::Moved(pos) => {
                let size = window.outer_size().unwrap_or_default();
                let centre = (pos.x + size.width as i32 / 2, pos.y + size.height as i32 / 2);
                lock(window.app_handle()).settings.centre = Some(centre);
                DIRTY.store(true, Ordering::Relaxed);
            }
            WindowEvent::DragDrop(drop) => {
                let app = window.app_handle();
                match drop {
                    DragDropEvent::Enter { .. } | DragDropEvent::Over { .. } => {
                        let _ = app.emit("drag-hover", true);
                    }
                    DragDropEvent::Leave => {
                        let _ = app.emit("drag-hover", false);
                    }
                    DragDropEvent::Drop { paths, .. } => {
                        let _ = app.emit("drag-hover", false);
                        let (added, errors) = lock(app).store.add(paths);
                        let _ = app.emit("dropped", added);
                        refresh(app);
                        warn(app, "Couldn’t put that in the bag", errors);
                    }
                    _ => {}
                }
            }
            _ => {}
        })
        .setup(|app| {
            #[cfg(target_os = "macos")]
            app.set_activation_policy(tauri::ActivationPolicy::Accessory);

            let config = app.path().app_config_dir()?;
            // Files live in local (not roaming) app data, like Application Support
            // on the Mac. Elsewhere (testing this build on a Mac) it keeps to its
            // own folder, clear of the Mac app's bag.
            #[cfg(windows)]
            let support = app.path().local_data_dir()?.join("Birkin");
            #[cfg(not(windows))]
            let support = app.path().app_local_data_dir()?;
            // Development builds can keep everything in a scratch folder.
            #[cfg(debug_assertions)]
            let (config, support) = match std::env::var_os("BIRKIN_DATA_DIR") {
                Some(dir) => (PathBuf::from(&dir), PathBuf::from(dir)),
                None => (config, support),
            };
            std::fs::create_dir_all(&config)?;
            let settings_path = config.join("settings.json");
            let settings: Settings =
                std::fs::read(&settings_path).ok().and_then(|d| serde_json::from_slice(&d).ok()).unwrap_or_default();
            let fallback = app.path().desktop_dir().unwrap_or_else(|_| support.clone());
            let on_top = settings.always_on_top;
            app.manage(Shared(Mutex::new(State {
                settings,
                store: BagStore::new(support, fallback),
                tray: None,
                settings_path,
            })));

            let handle = app.handle().clone();
            let tray = TrayIconBuilder::with_id("bag")
                .icon(app.default_window_icon().cloned().ok_or("no icon")?)
                .tooltip("Birkin")
                .menu(&build_menu(&handle)?)
                .show_menu_on_left_click(true)
                .build(app)?;
            lock(&handle).tray = Some(tray);

            if let Some(window) = bag_window(&handle) {
                let _ = window.set_always_on_top(on_top);
            }
            fit_window(&handle, false);

            // Window position is saved once it's been still for a moment.
            let saver = handle.clone();
            std::thread::spawn(move || loop {
                std::thread::sleep(Duration::from_secs(2));
                if DIRTY.swap(false, Ordering::Relaxed) {
                    save_settings(&lock(&saver));
                }
            });
            Ok(())
        })
        .build(tauri::generate_context!())
        .expect("error while building Birkin")
        .run(|app, event| {
            if let tauri::RunEvent::Exit = event {
                save_settings(&lock(app));
            }
        });
}
