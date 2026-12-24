//! Reads the packed numbers of a route file. The formats are BRouter's (MIT, see BROUTER-LICENSE).

pub struct Bits<'a> {
    data: &'a [u8],
    at: usize,
}

impl<'a> Bits<'a> {
    pub fn new(data: &'a [u8]) -> Self {
        Self { data, at: 0 }
    }

    /// How many bits were read.
    pub fn position(&self) -> usize {
        self.at
    }

    /// Whether more was read than there is.
    pub fn over(&self) -> bool {
        self.at > self.data.len() * 8
    }

    pub fn skip(&mut self, bits: usize) {
        self.at += bits;
    }

    #[inline]
    pub fn bit(&mut self) -> bool {
        let b = self.data.get(self.at >> 3).copied().unwrap_or(0);
        let v = (b >> (self.at & 7)) & 1 == 1;
        self.at += 1;
        v
    }

    /// Up to 32 bits, the lowest first.
    #[inline]
    pub fn take(&mut self, count: u32) -> u32 {
        let from = self.at >> 3;
        let wide = match self.data.get(from..from + 8) {
            Some(b) => u64::from_le_bytes([b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7]]),
            None => (0..6).fold(0, |w, i| {
                w | (self.data.get(from + i).copied().unwrap_or(0) as u64) << (8 * i)
            }),
        };
        let v = (wide >> (self.at & 7)) & ((1u64 << count) - 1);
        self.at += count as usize;
        v as u32
    }

    /// The same, the highest first.
    pub fn take_reversed(&mut self, count: u32) -> u32 {
        (0..count).fold(0, |v, _| v << 1 | self.bit() as u32)
    }

    /// A number from 0 to `max`.
    pub fn bounded(&mut self, max: u32) -> u32 {
        let (mut v, mut one) = (0, 1);
        while one != 0 && v | one <= max {
            if self.bit() {
                v |= one;
            }
            one <<= 1;
        }
        v
    }

    /// A small number takes few bits, a large one more.
    pub fn number(&mut self) -> u32 {
        // Look at a whole word first: nearly all numbers are short.
        let from = self.at >> 3;
        let mut zeros = 0;
        let word = match self.data.get(from..from + 8) {
            Some(b) => u64::from_le_bytes([b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7]]) >> (self.at & 7),
            None => 0,
        };
        if word as u32 != 0 {
            zeros = word.trailing_zeros();
            self.at += zeros as usize + 1;
        } else {
            while !self.bit() {
                zeros += 1;
                if zeros > 31 {
                    return 0;
                }
            }
        }
        let range = ((1u64 << zeros) - 1) as u32;
        range + self.take(zeros)
    }

    pub fn noisy(&mut self, noise: u32) -> u32 {
        self.take(noise) | self.number() << noise
    }

    pub fn difference(&mut self, noise: u32) -> i32 {
        let low = if noise > 0 {
            self.take(noise) as i32 - (1 << (noise - 1))
        } else {
            0
        };
        let high = (self.number() << noise) as i32;
        low.wrapping_add(if high != 0 && self.bit() {
            high.wrapping_neg()
        } else {
            high
        })
    }

    pub fn predicted(&mut self, guess: i32) -> i32 {
        guess.wrapping_add(self.difference(noise_of(guess)))
    }

    /// Sorted numbers, stored as a tree of halves.
    pub fn sorted(&mut self, out: &mut [u32], next: i32, value: u32) {
        if out.is_empty() {
            return;
        }
        if out.len() == 1 {
            out[0] = if next >= 0 {
                value | self.take_reversed(next as u32 + 1)
            } else {
                value
            };
            return;
        }
        if next < 0 {
            out.fill(value);
            return;
        }
        let first = self.bounded(out.len() as u32) as usize;
        let (a, b) = out.split_at_mut(first);
        self.sorted(a, next - 1, value);
        self.sorted(b, next - 1, value | 1 << next);
    }
}

/// Writes the same numbers. Each function is the mirror of the one with its name in [`Bits`].
#[derive(Default)]
pub struct Pen {
    data: Vec<u8>,
    at: usize,
}

impl Pen {
    pub fn done(self) -> Vec<u8> {
        self.data
    }

    pub fn bit(&mut self, on: bool) {
        if self.at >> 3 == self.data.len() {
            self.data.push(0);
        }
        if on {
            self.data[self.at >> 3] |= 1 << (self.at & 7);
        }
        self.at += 1;
    }

    pub fn take(&mut self, count: u32, v: u32) {
        (0..count).for_each(|i| self.bit(v >> i & 1 == 1));
    }

    pub fn take_reversed(&mut self, count: u32, v: u32) {
        (0..count).rev().for_each(|i| self.bit(v >> i & 1 == 1));
    }

    pub fn bounded(&mut self, max: u32, value: u32) {
        let (mut v, mut one) = (0, 1);
        while one != 0 && v | one <= max {
            self.bit(value & one != 0);
            v |= value & one;
            one <<= 1;
        }
    }

    pub fn number(&mut self, v: u32) {
        let zeros = (v as u64 + 1).ilog2();
        (0..zeros).for_each(|_| self.bit(false));
        self.bit(true);
        self.take(zeros, (v as u64 + 1 - (1 << zeros)) as u32);
    }

    pub fn noisy(&mut self, noise: u32, v: u32) {
        self.take(noise, v & ((1 << noise) - 1));
        self.number(v >> noise);
    }

    pub fn difference(&mut self, noise: u32, d: i32) {
        let (size, half) = (1i32 << noise, if noise > 0 { 1 << (noise - 1) } else { 0 });
        let low = if noise > 0 {
            (d + half).rem_euclid(size) - half
        } else {
            0
        };
        if noise > 0 {
            self.take(noise, (low + half) as u32);
        }
        let high = d - low;
        self.number(high.unsigned_abs() >> noise);
        if high != 0 {
            self.bit(high < 0);
        }
    }

    pub fn predicted(&mut self, guess: i32, v: i32) {
        self.difference(noise_of(guess), v - guess);
    }

    pub fn sorted(&mut self, l: &[u32], next: i32) {
        if l.is_empty() || (l.len() > 1 && next < 0) {
            return;
        }
        if l.len() == 1 {
            if next >= 0 {
                self.take_reversed(next as u32 + 1, l[0] & (((1u64 << (next + 1)) - 1) as u32));
            }
            return;
        }
        let first = l.partition_point(|v| v >> next & 1 == 0);
        self.bounded(l.len() as u32, first as u32);
        self.sorted(&l[..first], next - 1);
        self.sorted(&l[first..], next - 1);
    }
}

/// How many low bits of a difference are taken as they are, from the size of the guess.
fn noise_of(guess: i32) -> u32 {
    let (mut p, mut noise) = (guess.unsigned_abs(), 0);
    while p > 2 {
        noise += 1;
        p >>= 1;
    }
    noise
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn small_numbers() {
        // 1 is 0; 01x is 1 or 2.
        let mut b = Bits::new(&[0b0010_1101]);
        assert_eq!((b.number(), b.bit(), b.number()), (0, false, 0));
        let mut b = Bits::new(&[0b110]);
        assert_eq!(b.number(), 2);
    }

    #[test]
    fn past_the_end_is_zero_and_no_crash() {
        let mut b = Bits::new(&[]);
        assert_eq!(b.take(20), 0);
        assert_eq!(b.number(), 0);
    }

    #[test]
    fn what_is_written_is_read() {
        // Every function with numbers from a small generator, mixed in one stream.
        let mut seed = 7u64;
        let mut rnd = |n: u64| {
            seed = seed.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
            (seed >> 33) % n
        };
        for _ in 0..300 {
            let (v, d) = (rnd(1 << 20) as u32, rnd(1 << 21) as i32 - (1 << 20));
            let (noise, guess) = (rnd(12) as u32, rnd(9000) as i32 - 4500);
            let max = rnd(1 << 14) as u32;
            let within = rnd(max as u64 + 1) as u32;
            let mut l: Vec<u32> = (0..rnd(60)).map(|_| rnd(1 << 30) as u32).collect();
            l.sort_unstable();
            let mut p = Pen::default();
            p.number(v);
            p.noisy(noise, v);
            p.difference(noise, d);
            p.predicted(guess, d);
            p.bounded(max, within);
            p.sorted(&l, 29);
            p.take_reversed(20, v);
            let bytes = p.done();
            let mut b = Bits::new(&bytes);
            assert_eq!((b.number(), b.noisy(noise)), (v, v));
            assert_eq!((b.difference(noise), b.predicted(guess)), (d, d));
            assert_eq!(b.bounded(max), within);
            let mut o = vec![0; l.len()];
            b.sorted(&mut o, 29, 0);
            assert_eq!(o, l);
            assert_eq!(b.take_reversed(20), v);
            assert_eq!(b.position().div_ceil(8), bytes.len());
        }
    }
}
