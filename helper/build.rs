//! Gives the program for Windows its icon and the details in its properties.

fn main() {
    println!("cargo:rerun-if-changed=icon.ico");
    if std::env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("windows") {
        winresource::WindowsResource::new()
            .set_icon("icon.ico")
            .set("ProductName", "PearPort Helper")
            .set("FileDescription", "PearPort Helper")
            .compile()
            .expect("the icon can't be added");
    }
}
