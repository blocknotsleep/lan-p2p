//! JNI calls run on separate worker threads. Keep only process-local cancellation
//! flags; never write a pending cancellation to the pairing registry.
use anyhow::{Result, ensure};
use std::collections::HashMap;
use std::sync::{
    Arc, LazyLock, Mutex,
    atomic::{AtomicBool, Ordering},
};
use std::time::Instant;

enum Slot {
    Running(Arc<AtomicBool>),
    // Cancel can arrive before Java has obtained the content provider's fd.
    Early(Instant),
}

static JOBS: LazyLock<Mutex<HashMap<String, Slot>>> = LazyLock::new(|| Mutex::new(HashMap::new()));

pub(crate) struct Job {
    key: Option<String>,
    cancelled: Arc<AtomicBool>,
}

fn valid(key: &str) -> Result<()> {
    ensure!(!key.is_empty() && key.len() <= 128, "无效的任务编号");
    Ok(())
}

impl Job {
    pub fn start(key: Option<String>) -> Result<Self> {
        let cancelled = Arc::new(AtomicBool::new(false));
        if let Some(id) = &key {
            valid(id)?;
            let mut jobs = JOBS.lock().unwrap_or_else(|e| e.into_inner());
            match jobs.get(id) {
                Some(Slot::Running(_)) => anyhow::bail!("任务正在执行"),
                Some(Slot::Early(t)) if t.elapsed().as_secs() < 120 => {
                    jobs.remove(id);
                    anyhow::bail!("传输已取消")
                }
                _ => {}
            }
            jobs.insert(id.clone(), Slot::Running(cancelled.clone()));
        }
        Ok(Self { key, cancelled })
    }

    pub fn check(&self) -> Result<()> {
        ensure!(!self.cancelled.load(Ordering::Acquire), "传输已取消");
        Ok(())
    }
}

impl Drop for Job {
    fn drop(&mut self) {
        if let Some(id) = &self.key {
            JOBS.lock().unwrap_or_else(|e| e.into_inner()).remove(id);
        }
    }
}

pub fn abort(key: String) -> Result<()> {
    valid(&key)?;
    let mut jobs = JOBS.lock().unwrap_or_else(|e| e.into_inner());
    jobs.retain(|_, slot| !matches!(slot, Slot::Early(t) if t.elapsed().as_secs() >= 120));
    if let Some(Slot::Running(flag)) = jobs.get(&key) {
        flag.store(true, Ordering::Release);
    } else if jobs.len() < 128 {
        jobs.insert(key, Slot::Early(Instant::now()));
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn cancellation_is_scoped_and_covers_slow_file_providers() {
        let a = Job::start(Some("a".into())).unwrap();
        let b = Job::start(Some("b".into())).unwrap();
        assert!(Job::start(Some("b".into())).is_err());
        abort("a".into()).unwrap();
        assert!(a.check().is_err());
        b.check().unwrap();
        abort("slow".into()).unwrap();
        assert!(Job::start(Some("slow".into())).is_err());
    }
}
