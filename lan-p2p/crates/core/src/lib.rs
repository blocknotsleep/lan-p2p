//! 局域网文件互传的共享逻辑。平台层负责身份认证、文件访问与交互。

pub mod stream;
pub mod trust;

pub mod delivery;
pub mod node;
mod pairing;
mod session;
mod store;
mod upload;
