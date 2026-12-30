//! The signs a circle can show under the pointer. Each is described once, in px at 100 % from the middle of a circle 12 across,
//! and turned into how much of each screen pixel it covers, so that it is as smooth at any scale and the same wherever drawn.

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Sign {
    Cross,
    Plus,
    Minus,
    Square,
    /// Two corners pointing away from each other, as on a Mac's size button.
    Arrows,
    Up,
    Down,
    Dot,
    /// Nothing: the circle stays plain.
    Bare,
}

enum Shape {
    /// A line with round ends, 1.5 px thick: from x, y to x, y.
    Line([f32; 4]),
    /// A filled triangle, its corners in clockwise order as seen on screen (y grows downward).
    Triangle([(f32, f32); 3]),
    Disc(f32),
}

impl Sign {
    /// In the order the settings window offers them; a sign is stored by its place here, so new ones go at the end.
    pub const ALL: [Sign; 9] = [Sign::Cross, Sign::Plus, Sign::Minus, Sign::Square, Sign::Arrows, Sign::Up, Sign::Down, Sign::Dot, Sign::Bare];

    pub fn number(self) -> u32 {
        Self::ALL.iter().position(|s| *s == self).unwrap_or(0) as u32
    }

    pub fn from_number(n: u32) -> Option<Sign> {
        Self::ALL.get(n as usize).copied()
    }

    fn shapes(self) -> &'static [Shape] {
        use Shape::*;
        match self {
            Sign::Cross => &[Line([-2.6, -2.6, 2.6, 2.6]), Line([-2.6, 2.6, 2.6, -2.6])],
            Sign::Plus => &[Line([-3.2, 0.0, 3.2, 0.0]), Line([0.0, -3.2, 0.0, 3.2])],
            Sign::Minus => &[Line([-3.2, 0.0, 3.2, 0.0])],
            Sign::Square => &[Line([-2.4, -2.4, 2.4, -2.4]), Line([2.4, -2.4, 2.4, 2.4]), Line([2.4, 2.4, -2.4, 2.4]), Line([-2.4, 2.4, -2.4, -2.4])],
            Sign::Arrows => &[Triangle([(-3.3, -3.3), (1.7, -3.3), (-3.3, 1.7)]), Triangle([(3.3, 3.3), (-1.7, 3.3), (3.3, -1.7)])],
            Sign::Up => &[Line([-3.0, 1.4, 0.0, -1.6]), Line([0.0, -1.6, 3.0, 1.4])],
            Sign::Down => &[Line([-3.0, -1.4, 0.0, 1.6]), Line([0.0, 1.6, 3.0, -1.4])],
            Sign::Dot => &[Disc(2.2)],
            Sign::Bare => &[],
        }
    }

    /// How much of the pixel whose middle is `dx`, `dy` from the circle's middle the sign covers, at `scale` screen pixels to
    /// one at 100 %.
    pub fn coverage(self, dx: f32, dy: f32, scale: f32) -> f32 {
        let (x, y) = (dx / scale, dy / scale);
        self.shapes()
            .iter()
            .map(|shape| {
                // (how far inside the shape the point is, px at 100 %; negative outside)
                let inside = match *shape {
                    Shape::Line([ax, ay, bx, by]) => 0.75 - from_line(x, y, (ax, ay), (bx, by)),
                    Shape::Disc(r) => r - x.hypot(y),
                    Shape::Triangle(c) => {
                        let edges = [(c[0], c[1]), (c[1], c[2]), (c[2], c[0])];
                        let near = edges.iter().map(|&(a, b)| from_line(x, y, a, b)).fold(f32::MAX, f32::min);
                        let within = edges.iter().all(|&((ax, ay), (bx, by))| (bx - ax) * (y - ay) - (by - ay) * (x - ax) >= 0.0);
                        if within { near } else { -near }
                    }
                };
                (inside * scale + 0.5).clamp(0.0, 1.0)
            })
            .fold(0.0, f32::max)
    }
}

fn from_line(x: f32, y: f32, (ax, ay): (f32, f32), (bx, by): (f32, f32)) -> f32 {
    let (vx, vy) = (bx - ax, by - ay);
    let along = (((x - ax) * vx + (y - ay) * vy) / (vx * vx + vy * vy)).clamp(0.0, 1.0);
    (x - ax - along * vx).hypot(y - ay - along * vy)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The sign as the settings draw it on a circle, at `scale`: which pixels are inked.
    fn inked(sign: Sign, scale: f32) -> Vec<(i32, i32)> {
        let reach = (6.0 * scale).ceil() as i32;
        let mut out = Vec::new();
        for y in -reach..reach {
            for x in -reach..reach {
                if sign.coverage(x as f32 + 0.5, y as f32 + 0.5, scale) > 0.5 {
                    out.push((x, y));
                }
            }
        }
        out
    }

    #[test]
    fn every_sign_but_the_bare_one_shows_and_stays_on_its_circle() {
        for sign in Sign::ALL {
            for scale in [1.0, 1.25, 1.5, 2.0] {
                let pixels = inked(sign, scale);
                assert_eq!(pixels.is_empty(), sign == Sign::Bare, "{sign:?} at {scale}");
                let far = pixels.iter().map(|&(x, y)| (x as f32 + 0.5).hypot(y as f32 + 0.5)).fold(0.0, f32::max);
                assert!(far <= 6.0 * scale - 0.5, "{sign:?} at {scale} reaches {far}");
            }
        }
    }

    #[test]
    fn no_two_signs_look_alike() {
        let pictures: Vec<_> = Sign::ALL.iter().map(|s| inked(*s, 1.0)).collect();
        for (i, one) in pictures.iter().enumerate() {
            for (j, other) in pictures.iter().enumerate().skip(i + 1) {
                assert_ne!(one, other, "{:?} and {:?}", Sign::ALL[i], Sign::ALL[j]);
            }
        }
    }

    #[test]
    fn a_stored_number_gives_its_sign_back() {
        for sign in Sign::ALL {
            assert_eq!(Sign::from_number(sign.number()), Some(sign));
        }
        assert_eq!(Sign::from_number(99), None);
    }
}
