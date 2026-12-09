//! The root of the server library: the C ABI on the real tracking tier, so a
//! host with no screen (a cgo service, a C daemon) tracks faces and runs the
//! inference rail over the frames a client sends it. Referencing the abi here
//! is what puts every goss_* export into the library.

comptime {
    _ = @import("abi");
}
