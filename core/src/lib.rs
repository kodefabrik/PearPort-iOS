//! The part of PearPort that talks to iOS over its own network services.

pub mod image;

// The way from the iPhone to itself, and the function that Swift calls.
#[cfg(unix)]
mod direct;
#[cfg(unix)]
mod install;
#[cfg(unix)]
mod interface;
