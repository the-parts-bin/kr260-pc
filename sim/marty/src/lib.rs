//! C interface to MartyPC's EGA card (marty_core::devices::ega), the golden
//! model of the EGA's CPU side: I/O registers, CPU memory reads and writes
//! through the graphics controller, and the four video RAM planes.

use marty_core::{
    bus::{DeviceRunTimeUnit, IoDevice, MemoryMappedDevice},
    device_traits::videocard::{ClockingMode, VideoCard},
    devices::{ega::EGACard, vga::VGACard},
    tracelogger::TraceLogger,
};

#[no_mangle]
pub extern "C" fn marty_ega_new() -> *mut EGACard {
    Box::into_raw(Box::new(EGACard::new(TraceLogger::None, ClockingMode::Character, false, None)))
}

/// # Safety
/// `ega` comes from marty_ega_new and is not used afterwards.
#[no_mangle]
pub unsafe extern "C" fn marty_ega_free(ega: *mut EGACard) {
    drop(Box::from_raw(ega));
}

/// # Safety
/// `ega` comes from marty_ega_new.
#[no_mangle]
pub unsafe extern "C" fn marty_ega_io_write(ega: *mut EGACard, port: u16, data: u8) {
    IoDevice::write_u8(&mut *ega, port, data, None, DeviceRunTimeUnit::SystemTicks(0), None);
}

/// # Safety
/// `ega` comes from marty_ega_new.
#[no_mangle]
pub unsafe extern "C" fn marty_ega_io_read(ega: *mut EGACard, port: u16) -> u8 {
    IoDevice::read_u8(&mut *ega, port, DeviceRunTimeUnit::SystemTicks(0))
}

/// # Safety
/// `ega` comes from marty_ega_new.
#[no_mangle]
pub unsafe extern "C" fn marty_ega_mem_write(ega: *mut EGACard, address: u32, data: u8) {
    MemoryMappedDevice::mmio_write_u8(&mut *ega, address as usize, data, 0, None);
}

/// # Safety
/// `ega` comes from marty_ega_new.
#[no_mangle]
pub unsafe extern "C" fn marty_ega_mem_read(ega: *mut EGACard, address: u32) -> u8 {
    MemoryMappedDevice::mmio_read_u8(&mut *ega, address as usize, 0, None).0
}

/// Byte `offset` of video RAM plane `plane` (0-3).
///
/// # Safety
/// `ega` comes from marty_ega_new.
#[no_mangle]
pub unsafe extern "C" fn marty_ega_plane(ega: *const EGACard, plane: u32, offset: u32) -> u8 {
    VideoCard::plane_slice(&*ega, plane as usize)[offset as usize & 0xffff]
}

/// Runs the card for `us` microseconds of its dot clock.
///
/// # Safety
/// `ega` comes from marty_ega_new.
#[no_mangle]
pub unsafe extern "C" fn marty_ega_run(ega: *mut EGACard, us: f64) {
    VideoCard::run(&mut *ega, DeviceRunTimeUnit::Microseconds(us), &mut None, None);
}

/// The last complete frame: one byte per dot (a 6-bit EGA colour), `*w` by
/// `*h` with rows `*stride` bytes apart; returns the buffer.
///
/// # Safety
/// `ega` comes from marty_ega_new; the pointers are valid. The buffer lives
/// until the next call on `ega`.
#[no_mangle]
pub unsafe extern "C" fn marty_ega_frame(ega: *const EGACard, w: *mut u32, h: *mut u32, stride: *mut u32) -> *const u8 {
    let e = VideoCard::display_extents(&*ega);
    *w = e.field_w;
    *h = e.field_h;
    *stride = e.row_stride as u32;
    VideoCard::display_buf(&*ega).as_ptr()
}

// The VGA: the same calls (its frame buffer is 32-bit RGBA, rows `*stride`
// pixels apart)

#[no_mangle]
pub extern "C" fn marty_vga_new() -> *mut VGACard {
    Box::into_raw(Box::new(VGACard::new(TraceLogger::None, ClockingMode::Character, false, None)))
}

/// # Safety
/// `vga` comes from marty_vga_new and is not used afterwards.
#[no_mangle]
pub unsafe extern "C" fn marty_vga_free(vga: *mut VGACard) {
    drop(Box::from_raw(vga));
}

/// # Safety
/// `vga` comes from marty_vga_new.
#[no_mangle]
pub unsafe extern "C" fn marty_vga_io_write(vga: *mut VGACard, port: u16, data: u8) {
    IoDevice::write_u8(&mut *vga, port, data, None, DeviceRunTimeUnit::SystemTicks(0), None);
}

/// # Safety
/// `vga` comes from marty_vga_new.
#[no_mangle]
pub unsafe extern "C" fn marty_vga_io_read(vga: *mut VGACard, port: u16) -> u8 {
    IoDevice::read_u8(&mut *vga, port, DeviceRunTimeUnit::SystemTicks(0))
}

/// # Safety
/// `vga` comes from marty_vga_new.
#[no_mangle]
pub unsafe extern "C" fn marty_vga_mem_write(vga: *mut VGACard, address: u32, data: u8) {
    MemoryMappedDevice::mmio_write_u8(&mut *vga, address as usize, data, 0, None);
}

/// # Safety
/// `vga` comes from marty_vga_new.
#[no_mangle]
pub unsafe extern "C" fn marty_vga_run(vga: *mut VGACard, us: f64) {
    VideoCard::run(&mut *vga, DeviceRunTimeUnit::Microseconds(us), &mut None, None);
}

/// # Safety
/// `vga` comes from marty_vga_new; the pointers are valid.
#[no_mangle]
pub unsafe extern "C" fn marty_vga_frame(vga: *const VGACard, w: *mut u32, h: *mut u32, stride: *mut u32) -> *const u8 {
    let e = VideoCard::display_extents(&*vga);
    *w = e.field_w;
    *h = e.field_h;
    *stride = e.row_stride as u32;
    VideoCard::display_buf(&*vga).as_ptr()
}
