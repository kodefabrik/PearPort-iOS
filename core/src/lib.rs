//! The part of PearPort that talks to iOS over its own network services, as one C
//! function for Swift. It is described in pearport_core.h.

mod direct;
pub mod image;
mod install;

use std::{
    ffi::{CStr, OsStr, c_char},
    os::unix::ffi::OsStrExt,
    path::Path,
    slice,
};

/// Copies a text into the caller's buffer, cut at a whole character if it's too long.
///
/// # Safety
/// `buffer` must be valid for writing `capacity` bytes.
unsafe fn write_message(text: &str, buffer: *mut c_char, capacity: usize) {
    if buffer.is_null() || capacity == 0 {
        return;
    }
    let end = text.floor_char_boundary(capacity - 1);
    unsafe {
        buffer.cast::<u8>().copy_from_nonoverlapping(text.as_ptr(), end);
        buffer.add(end).write(0);
    }
}

/// # Safety
/// `record` must be valid for reading `length` bytes, `folder` must be a C string, and
/// `message` must be valid for writing `capacity` bytes.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn pearport_install_image(
    record: *const u8,
    length: usize,
    folder: *const c_char,
    message: *mut c_char,
    capacity: usize,
) -> bool {
    let record = unsafe { slice::from_raw_parts(record, length) };
    let folder = Path::new(OsStr::from_bytes(unsafe { CStr::from_ptr(folder) }.to_bytes()));
    let outcome = install::install(record, folder);
    let succeeded = outcome.is_ok();
    let text = outcome.unwrap_or_else(|problem| problem);
    unsafe { write_message(&text, message, capacity) };
    succeeded
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn cuts_messages_at_a_whole_character() {
        let mut buffer = [1; 6];
        unsafe { write_message("Café Zürich", buffer.as_mut_ptr(), buffer.len()) };
        let text = unsafe { CStr::from_ptr(buffer.as_ptr()) };
        assert_eq!(text.to_str(), Ok("Café"));
    }
}
