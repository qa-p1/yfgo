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
        let mut wide = 0u64;
        for i in 0..6 {
            wide |= (self.data.get(from + i).copied().unwrap_or(0) as u64) << (8 * i);
        }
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
        while v | one <= max {
            if self.bit() {
                v |= one;
            }
            one <<= 1;
        }
        v
    }

    /// A small number takes few bits, a large one more.
    pub fn number(&mut self) -> u32 {
        let mut zeros = 0;
        while !self.bit() {
            zeros += 1;
            if zeros > 31 {
                return 0;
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
        low + if high != 0 && self.bit() { -high } else { high }
    }

    pub fn predicted(&mut self, guess: i32) -> i32 {
        let (mut p, mut noise) = (guess.unsigned_abs(), 0);
        while p > 2 {
            noise += 1;
            p >>= 1;
        }
        guess + self.difference(noise)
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
}
