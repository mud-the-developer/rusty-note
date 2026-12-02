#[cfg(windows)]
mod canvas;
pub mod diagram;
pub mod document;
pub mod draft;
pub mod edit;
#[cfg(windows)]
pub mod editor;
pub mod file_tree;
#[cfg(windows)]
mod ime;
#[cfg(windows)]
pub mod inline;
pub mod inline_projection;
pub mod inline_session;
pub mod layout;
#[cfg(target_os = "macos")]
pub mod macos;
pub mod motion;
pub mod notes;
pub mod placement;
#[cfg(windows)]
pub mod prompt;
#[cfg(any(windows, target_os = "macos", test))]
mod quick_open;
#[cfg(windows)]
mod quick_picker;
pub mod store;
#[cfg(any(windows, target_os = "macos", test))]
mod theme;
pub mod viewer;

#[cfg(windows)]
pub mod desktop;
#[cfg(windows)]
pub mod image_viewer;
#[cfg(windows)]
pub mod images;
#[cfg(windows)]
pub mod native;
