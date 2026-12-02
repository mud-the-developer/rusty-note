use std::{env, fs, path::PathBuf, process::Command};

fn main() {
    if env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("macos") {
        build_appkit();
        return;
    }
    println!("cargo:rerun-if-changed=assets/rusty-note.rc");
    println!("cargo:rerun-if-changed=assets/rusty-note.ico");
    if env::var("CARGO_CFG_TARGET_OS").as_deref() != Ok("windows") {
        return;
    }
    let sdk = env::var_os("WindowsSdkDir")
        .map(PathBuf::from)
        .unwrap_or_else(|| {
            PathBuf::from(env::var_os("ProgramFiles(x86)").expect("Windows SDK is required"))
                .join("Windows Kits/10")
        });
    let compiler = fs::read_dir(sdk.join("bin"))
        .expect("Windows SDK bin directory is required")
        .filter_map(|entry| entry.ok())
        .map(|entry| entry.path().join("x64/rc.exe"))
        .filter(|path| path.is_file())
        .max()
        .expect("Windows SDK x64 resource compiler is required");
    let resource = PathBuf::from(env::var_os("OUT_DIR").unwrap()).join("rusty-note.res");
    let status = Command::new(compiler)
        .args(["/nologo", "/fo"])
        .arg(&resource)
        .arg("assets/rusty-note.rc")
        .status()
        .expect("Could not start the Windows resource compiler");
    assert!(status.success(), "Could not compile the Rusty Note icon");
    println!("cargo:rustc-link-arg-bin=rusty-note={}", resource.display());
    if env::var("CARGO_CFG_TARGET_ENV").as_deref() == Ok("msvc") {
        println!("cargo:rustc-link-arg-bin=rusty-note=/MANIFEST:EMBED");
        println!(concat!(
            "cargo:rustc-link-arg-bin=rusty-note=/MANIFESTDEPENDENCY:type='win32' ",
            "name='Microsoft.Windows.Common-Controls' version='6.0.0.0' ",
            "processorArchitecture='*' publicKeyToken='6595b64144ccf1df' language='*'"
        ));
    }
}

fn build_appkit() {
    let out = PathBuf::from(env::var_os("OUT_DIR").unwrap());
    let arch = match env::var("CARGO_CFG_TARGET_ARCH").unwrap().as_str() {
        "aarch64" => "arm64",
        "x86_64" => "x86_64",
        other => panic!("Unsupported macOS architecture: {other}"),
    };
    println!("cargo:rerun-if-changed=macos");
    println!("cargo:rerun-if-env-changed=MACOSX_DEPLOYMENT_TARGET");
    let min = env::var("MACOSX_DEPLOYMENT_TARGET").unwrap_or_else(|_| "12.0".into());
    let mut archive = Command::new("xcrun");
    archive
        .args(["libtool", "-static", "-o"])
        .arg(out.join("libnote_ui.a"));
    for unit in ["App", "Preview", "Navigation", "NoteText"] {
        let object = out.join(format!("{unit}.o"));
        let status = Command::new("xcrun")
            .args([
                "--sdk",
                "macosx",
                "clang",
                "-fobjc-arc",
                "-O2",
                "-Wall",
                "-Werror",
                "-arch",
                arch,
            ])
            .arg(format!("-mmacosx-version-min={min}"))
            .arg("-c")
            .arg(format!("macos/{unit}.m"))
            .arg("-o")
            .arg(&object)
            .status()
            .expect("Install the Xcode Command Line Tools to build the AppKit UI");
        assert!(status.success(), "Could not compile macos/{unit}.m");
        archive.arg(object);
    }
    assert!(
        archive
            .status()
            .expect("Could not run Apple libtool")
            .success()
    );
    println!("cargo:rustc-link-search=native={}", out.display());
    println!("cargo:rustc-link-lib=static=note_ui");
    for framework in [
        "AppKit",
        "Foundation",
        "ImageIO",
        "CoreGraphics",
        "CoreServices",
        "UniformTypeIdentifiers",
    ] {
        println!("cargo:rustc-link-lib=framework={framework}");
    }
}
