mod console;
mod desktop;
mod loopback;

use anyhow::{Context, ensure};
use clap::{Parser, Subcommand};
use lan_p2p_core::node::{Event, Node};
use std::fs::File;
use std::io::{self, BufRead, IsTerminal, Read};
use std::net::{SocketAddr, TcpListener};
use std::path::{Path, PathBuf};
use std::process::ExitCode;
use std::thread;
use std::time::Duration;

type Result<T> = std::result::Result<T, Box<dyn std::error::Error + Send + Sync>>;

#[derive(Parser)]
#[command(version, about = "lan-p2p · 局域网加密文件互传")]
struct Cli {
    /// 设备身份和配对记录目录，默认 ~/.lan-p2p
    #[arg(long, global = true, value_name = "DIR")]
    state: Option<PathBuf>,
    #[command(subcommand)]
    command: Command,
}

#[derive(Subcommand)]
enum Command {
    #[command(hide = true)]
    Desktop {
        #[arg(long)]
        bind: SocketAddr,
        #[arg(long)]
        inbox: PathBuf,
        #[arg(long)]
        name: String,
    },
    /// 常驻接收已授权设备的上传，并提供待领取的文件
    Serve {
        #[arg(long, default_value = "0.0.0.0:47831")]
        bind: SocketAddr,
        /// 自动保存收到的文件，使用独立目录
        #[arg(long, value_name = "DIR")]
        inbox: PathBuf,
        #[arg(long, default_value = "Mac")]
        name: String,
        /// 启动时生成邀请，填写手机可访问的电脑局域网地址
        #[arg(long, value_name = "IP:PORT")]
        invite: Option<String>,
    },
    /// 生成一次性配对邀请，之前未使用的邀请将失效
    Invite {
        #[arg(value_name = "IP:PORT")]
        address: String,
        /// 只向标准输出写入邀请，用于管道传递
        #[arg(long)]
        text_only: bool,
    },
    /// 从标准输入读取一行邀请并配对
    Pair {
        #[arg(long, default_value = "CLI")]
        name: String,
    },
    /// 列出已配对设备及其到期时间
    Peers,
    /// 撤销设备授权
    Revoke { id: String },
    /// 指定一个文件供该设备主动领取
    Offer { id: String, file: PathBuf },
    /// 取消尚未被领取的文件
    Cancel { id: String },
    /// 上传到上次配对的电脑
    Send {
        file: PathBuf,
        #[arg(long, value_name = "IP:PORT", default_value = "")]
        address: String,
    },
    /// 从上次配对的电脑领取待收文件
    Receive {
        dir: PathBuf,
        #[arg(long, value_name = "IP:PORT", default_value = "")]
        address: String,
    },
    /// 本机加密回环自测，省略文件时用内置数据，接收端不落盘
    SelfTest { file: Option<PathBuf> },
}

fn main() -> ExitCode {
    match run(Cli::parse()) {
        Ok(()) => ExitCode::SUCCESS,
        Err(error) => {
            eprintln!("lan-p2p: {error:#}");
            ExitCode::FAILURE
        }
    }
}

fn run(cli: Cli) -> Result<()> {
    let state = cli.state;
    let node = || -> anyhow::Result<Node> {
        let state = match state {
            Some(dir) => dir,
            None => PathBuf::from(
                std::env::var_os("HOME")
                    .or_else(|| std::env::var_os("USERPROFILE"))
                    .context("请使用 --state 指定设备目录")?,
            )
            .join(".lan-p2p"),
        };
        Node::open(&state)
    };

    match cli.command {
        Command::Desktop { bind, inbox, name } => desktop::run(node()?, bind, inbox, name)?,
        Command::SelfTest { file } => self_test(file)?,
        Command::Serve {
            bind,
            inbox,
            name,
            invite,
        } => {
            serve(node()?, bind, &inbox, &name, invite.as_deref())?;
        }
        Command::Invite { address, text_only } => {
            if !text_only && !io::stdout().is_terminal() && !io::stderr().is_terminal() {
                return Err("请在交互终端显示二维码，或使用 --text-only 将邀请写入管道".into());
            }
            console::invitation(&node()?.invite(&address)?, text_only);
        }
        Command::Pair { name } => {
            if io::stdin().is_terminal() {
                eprintln!("请粘贴一次性邀请并按回车。");
            }
            let mut token = String::new();
            io::stdin().lock().take(2048).read_line(&mut token)?;
            let peer = node()?.pair(token.trim(), &name)?;
            println!("配对成功 · {}", console::peer_label(&peer));
        }
        Command::Peers => {
            let now = std::time::UNIX_EPOCH.elapsed()?.as_secs();
            for peer in node()?.peers()? {
                let days = peer.expires.saturating_sub(now).div_ceil(86_400);
                let status = if days == 0 {
                    String::from("已到期")
                } else {
                    format!("剩余 {days} 天")
                };
                println!(
                    "{}\t{status}\t到期时间（Unix 秒） {}",
                    console::peer_label(&peer),
                    peer.expires
                );
            }
        }
        Command::Revoke { id } => {
            node()?.revoke(&id)?;
            println!("已撤销授权 · {id}");
        }
        Command::Offer { id, file } => {
            node()?.offer(&id, &file)?;
            println!("等待设备 {id} 领取 · {}", file.display());
            eprintln!("每台设备仅保留最后一个文件，若领取中断请重新执行 offer。");
        }
        Command::Cancel { id } => {
            node()?.cancel_offer(&id)?;
            println!("已清除待领取文件 · {id}");
        }
        Command::Send { file, address } => {
            let node = node()?;
            node.check_export(&file)?;
            let (mut input, size) = open_file(&file)?;
            let name = file
                .file_name()
                .and_then(|s| s.to_str())
                .context("文件名不是 UTF-8")?;
            let receipt = node.send(
                &address,
                &mut input,
                name,
                size,
                &mut console::progress("上传"),
            )?;
            console::receipt("已发送", &receipt);
        }
        Command::Receive { dir, address } => {
            let receipt = node()?.receive(&address, &dir, &mut console::progress("下载"))?;
            console::receipt("已接收", &receipt);
        }
    }
    Ok(())
}

fn serve(
    node: Node,
    bind: SocketAddr,
    inbox: &Path,
    name: &str,
    invite: Option<&str>,
) -> anyhow::Result<()> {
    Node::validate_name(name)?;
    let listener = TcpListener::bind(bind).context("监听失败，请检查地址和端口")?;
    node.check_inbox(inbox).context("无法使用接收目录")?;
    eprintln!(
        "正在监听 {} · 自动接收至 {} · Ctrl+C 停止",
        listener.local_addr()?,
        inbox.canonicalize()?.display()
    );
    if let Some(address) = invite {
        if io::stdout().is_terminal() || io::stderr().is_terminal() {
            console::invitation(&node.invite(address)?, false);
        } else {
            eprintln!("输出已重定向，请在另一终端运行 invite 生成邀请。");
        }
    }
    // 共享监听端口，最多同时处理八个连接。单次失败后继续接收下一个连接。
    thread::scope(|scope| {
        for _ in 0..8 {
            scope.spawn(|| {
                loop {
                    let (tcp, source) = match listener.accept() {
                        Ok(pair) => pair,
                        Err(e) => {
                            eprintln!("接收连接失败 · {e}");
                            thread::sleep(Duration::from_secs(1));
                            continue;
                        }
                    };
                    let label = source.to_string();
                    match node.handle(tcp, inbox, name, &mut console::progress(&label)) {
                        Ok(Event::Online(_) | Event::Renamed(_) | Event::Reserved(_)) => (),
                        Ok(Event::Declined(peer)) => {
                            println!("设备拒绝接收 · {}", console::peer_label(&peer))
                        }
                        Ok(Event::Paired(peer)) => {
                            println!("配对成功 · {}", console::peer_label(&peer))
                        }
                        Ok(Event::Received(peer, file)) => console::receipt(
                            &format!("已接收 · {}", console::peer_label(&peer)),
                            &file,
                        ),
                        Ok(Event::Sent(peer, file)) => console::receipt(
                            &format!("已发送 · {}", console::peer_label(&peer)),
                            &file,
                        ),
                        Err(e) => eprintln!("{source} · 操作失败 · {e:#}"),
                    }
                }
            });
        }
    });
    Ok(())
}

fn open_file(path: &Path) -> anyhow::Result<(File, u64)> {
    ensure!(path.metadata()?.is_file(), "请选择普通文件");
    let input = File::open(path)?;
    let len = input.metadata()?.len();
    Ok((input, len))
}

fn self_test(path: Option<PathBuf>) -> Result<()> {
    let (input, length): (Box<dyn Read>, u64) = if let Some(path) = path {
        let (file, len) = open_file(&path)?;
        (Box::new(file), len)
    } else {
        (Box::new(io::repeat(0x5a)), 256 * 1024 + 3)
    };
    let digest = loopback::check(input, length)?;
    println!("本机自测通过 · TLS 1.3 双向认证 · {length} 字节");
    print!("SHA-256  ");
    for byte in digest {
        print!("{byte:02x}");
    }
    println!();
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use clap::CommandFactory;

    #[test]
    fn command_line_is_consistent() {
        Cli::command().debug_assert();
        assert!(Cli::try_parse_from(["lan-p2p", "serve"]).is_err());
        assert!(Cli::try_parse_from(["lan-p2p", "pair", "secret"]).is_err());
        assert!(Cli::try_parse_from(["lan-p2p", "send", "video.mov"]).is_ok());
    }

    #[test]
    fn accepts_only_regular_files() {
        let tmp = tempfile::tempdir().unwrap();
        assert!(open_file(tmp.path()).is_err());
        let file = tmp.path().join("录屏.mp4");
        std::fs::write(&file, b"abc").unwrap();
        assert_eq!(open_file(&file).unwrap().1, 3);
    }
}
