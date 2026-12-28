//! The part of PearPort that talks to iOS, as five C functions for Swift.
//! They are described in pearport_core.h.

mod direct;
pub mod image;
mod link;

use std::ffi::{CStr, c_char};

use link::{Action, Link, Outcome};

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
/// `record` must be valid for reading `length` bytes, `message` for writing `capacity`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn pearport_connect(
    record: *const u8,
    length: usize,
    message: *mut c_char,
    capacity: usize,
) -> *mut Link {
    let (link, text) = match Link::connect(unsafe { std::slice::from_raw_parts(record, length) }) {
        Ok((link, details)) => (Box::into_raw(Box::new(link)), details),
        Err(problem) => (std::ptr::null_mut(), problem),
    };
    unsafe { write_message(&text, message, capacity) };
    link
}

/// # Safety
/// `link` must come from `pearport_connect`, `folder` must be a C string, and
/// `message` valid for writing `capacity` bytes.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn pearport_prepare_image(
    link: &Link,
    folder: *const c_char,
    message: *mut c_char,
    capacity: usize,
) -> bool {
    let folder = unsafe { CStr::from_ptr(folder) }.to_string_lossy().into_owned();
    let outcome = link.perform(Action::PrepareImage(folder.into()));
    unsafe { report(outcome, message, capacity) }
}

/// # Safety
/// `link` must come from `pearport_connect`, and `message` be valid for writing
/// `capacity` bytes.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn pearport_set(
    link: &Link,
    latitude: f64,
    longitude: f64,
    message: *mut c_char,
    capacity: usize,
) -> bool {
    let outcome = link.perform(Action::Set { latitude, longitude });
    unsafe { report(outcome, message, capacity) }
}

/// # Safety
/// `link` must come from `pearport_connect`, and `message` be valid for writing
/// `capacity` bytes.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn pearport_clear(
    link: &Link,
    message: *mut c_char,
    capacity: usize,
) -> bool {
    let outcome = link.perform(Action::Clear);
    unsafe { report(outcome, message, capacity) }
}

/// # Safety
/// `link` must come from `pearport_connect` and must not be used afterwards.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn pearport_disconnect(link: *mut Link) {
    if !link.is_null() {
        unsafe { Box::from_raw(link) }.disconnect();
    }
}

/// # Safety
/// `message` must be valid for writing `capacity` bytes.
unsafe fn report(outcome: Outcome, message: *mut c_char, capacity: usize) -> bool {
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
