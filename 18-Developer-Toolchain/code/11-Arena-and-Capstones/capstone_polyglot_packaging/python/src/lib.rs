//! PyO3 binding stub for the polyglot capstone.
//!
//! It is built as an `abi3` extension (see the `abi3-py311` feature in Cargo.toml),
//! so one wheel per OS and architecture loads on every CPython from 3.11 upward
//! that has the GIL.
//! The functions mirror the C++ library's C API; they do not link against it,
//! because bundling the shared library into the wheel is the job of auditwheel
//! or delocate in a real pipeline, not of this lab.

#[pyo3::pymodule]
mod tensor_py {
    use pyo3::prelude::*;

    /// Add two integers, like `tensor_core_add` in the C++ library.
    #[pyfunction]
    fn add(a: i64, b: i64) -> i64 {
        a + b
    }

    /// The version of this crate, taken from Cargo.toml at compile time.
    #[pyfunction]
    fn version() -> &'static str {
        env!("CARGO_PKG_VERSION")
    }
}
