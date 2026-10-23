//! C interface to MartyPC's EGA card (marty_core::devices::ega), the golden
//! model of the EGA's CPU side: I/O registers, CPU memory reads and writes
//! through the graphics controller, and the four video RAM planes.

use marty_core::{
    bus::{DeviceRunTimeUnit, IoDevice, MemoryMappedDevice},
    device_traits::videocard::{ClockingMode, VideoCard},
    devices::ega::EGACard,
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
