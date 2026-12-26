//! The same work for many things, on all the cores of the device. The answers come in the order of the things.
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::Mutex;

/// All cores but one: the map and the screen want theirs, or it stutters while a city is made ready.
pub(crate) fn threads() -> usize {
    match std::thread::available_parallelism().map_or(2, |n| n.get()) {
        n @ 0..=2 => n.max(1),
        n => (n - 1).min(6),
    }
}

pub(crate) fn many<T: Sync, R: Send>(things: &[T], work: impl Fn(&T) -> R + Sync) -> Vec<R> {
    let n = threads().min(things.len());
    if n < 2 {
        return things.iter().map(work).collect();
    }
    let next = AtomicUsize::new(0);
    let done: Mutex<Vec<(usize, R)>> = Mutex::new(Vec::with_capacity(things.len()));
    std::thread::scope(|s| {
        for _ in 0..n {
            s.spawn(|| {
                while let Some((i, t)) = {
                    let i = next.fetch_add(1, Ordering::Relaxed);
                    things.get(i).map(|t| (i, t))
                } {
                    let r = work(t);
                    if let Ok(mut d) = done.lock() {
                        d.push((i, r));
                    }
                }
            });
        }
    });
    let mut l = done.into_inner().unwrap_or_else(|e| e.into_inner());
    l.sort_unstable_by_key(|d| d.0);
    l.into_iter().map(|d| d.1).collect()
}

#[cfg(test)]
mod tests {
    #[test]
    fn answers_come_in_order() {
        let l: Vec<u32> = (0..1000).collect();
        assert_eq!(super::many(&l, |n| n * 2), l.iter().map(|n| n * 2).collect::<Vec<_>>());
        assert!(super::many(&[] as &[u32], |n| *n).is_empty());
        assert_eq!(super::many(&[7], |n| *n), [7]);
    }
}
