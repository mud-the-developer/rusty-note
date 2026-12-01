//! Original 20-DIP line icons. Factory resources work on both window and print targets.
use super::*;
use windows_numerics::Matrix3x2;

#[derive(Clone, Copy)]
pub(super) enum Icon {
    Sidebar(bool),
    Open,
    NewNote,
    Pencil,
    Done,
    Pin(bool),
    Sun,
    Moon,
    Close,
    More,
}

pub(super) struct Icons {
    stroke: ID2D1StrokeStyle,
    moon: ID2D1PathGeometry,
}
fn pt(x: f32, y: f32) -> Vector2 {
    Vector2 { X: x, Y: y }
}

impl Icons {
    pub(super) fn new(factory: &ID2D1Factory) -> Result<Self> {
        unsafe {
            let stroke = factory.CreateStrokeStyle(
                &D2D1_STROKE_STYLE_PROPERTIES {
                    startCap: D2D1_CAP_STYLE_ROUND,
                    endCap: D2D1_CAP_STYLE_ROUND,
                    lineJoin: D2D1_LINE_JOIN_ROUND,
                    miterLimit: 1.0,
                    ..Default::default()
                },
                None,
            )?;
            let moon = factory.CreatePathGeometry()?;
            let sink = moon.Open()?;
            sink.BeginFigure(pt(11.1, 2.5), D2D1_FIGURE_BEGIN_FILLED);
            sink.AddBeziers(&[
                D2D1_BEZIER_SEGMENT {
                    point1: pt(4.2, 1.8),
                    point2: pt(0.3, 9.8),
                    point3: pt(5.0, 15.0),
                },
                D2D1_BEZIER_SEGMENT {
                    point1: pt(9.0, 19.2),
                    point2: pt(15.9, 17.4),
                    point3: pt(17.5, 12.8),
                },
                D2D1_BEZIER_SEGMENT {
                    point1: pt(10.6, 15.3),
                    point2: pt(5.9, 7.3),
                    point3: pt(11.1, 2.5),
                },
            ]);
            sink.EndFigure(D2D1_FIGURE_END_CLOSED);
            sink.Close()?;
            Ok(Self { stroke, moon })
        }
    }

    pub(super) fn draw(
        &self,
        target: &ID2D1RenderTarget,
        brush: &ID2D1SolidColorBrush,
        icon: Icon,
        x: f32,
        y: f32,
    ) {
        unsafe {
            let p = |(a, b): (f32, f32)| pt(x + a, y + b);
            let line = |a, b| target.DrawLine(p(a), p(b), brush, 1.6, &self.stroke);
            let path = |points: &[(f32, f32)]| {
                for segment in points.windows(2) {
                    line(segment[0], segment[1]);
                }
            };
            let oval = |cx, cy, r| D2D1_ELLIPSE {
                point: p((cx, cy)),
                radiusX: r,
                radiusY: r,
            };
            match icon {
                Icon::Sidebar(open) => {
                    let frame = D2D1_ROUNDED_RECT {
                        rect: rect(x + 2.3, y + 3.5, 15.4, 13.0),
                        radiusX: 2.0,
                        radiusY: 2.0,
                    };
                    target.DrawRoundedRectangle(&frame, brush, 1.6, &self.stroke);
                    line((7.8, 4.0), (7.8, 16.0));
                    if open {
                        target.FillRectangle(&rect(x + 4.0, y + 5.1, 2.4, 9.8), brush);
                    }
                }
                Icon::Open => {
                    path(&[
                        (2.4, 15.8),
                        (2.4, 4.6),
                        (7.7, 4.6),
                        (9.6, 6.6),
                        (15.9, 6.6),
                        (15.9, 9.0),
                    ]);
                    path(&[
                        (2.4, 15.8),
                        (5.0, 9.0),
                        (18.1, 9.0),
                        (15.3, 15.8),
                        (2.4, 15.8),
                    ]);
                }
                Icon::NewNote => {
                    path(&[
                        (4.2, 2.5),
                        (11.8, 2.5),
                        (16.0, 6.8),
                        (16.0, 17.5),
                        (4.2, 17.5),
                        (4.2, 2.5),
                    ]);
                    path(&[(11.7, 2.8), (11.7, 7.0), (15.7, 7.0)]);
                    line((7.3, 11.6), (12.8, 11.6));
                    line((10.1, 8.9), (10.1, 14.4));
                }
                Icon::Pencil => {
                    path(&[
                        (3.0, 16.8),
                        (4.1, 12.0),
                        (13.7, 2.5),
                        (17.3, 6.1),
                        (7.8, 15.6),
                        (3.0, 16.8),
                    ]);
                    line((11.8, 4.6), (15.2, 8.0));
                }
                Icon::Done => path(&[(3.1, 10.1), (7.8, 14.7), (17.2, 5.3)]),
                Icon::Pin(on) => {
                    // The pinned state stands upright even in monochrome.
                    let head = [
                        (6.0, 3.3),
                        (14.0, 3.3),
                        (12.8, 5.2),
                        (12.8, 9.1),
                        (15.1, 11.8),
                        (4.9, 11.8),
                        (7.2, 9.1),
                        (7.2, 5.2),
                        (6.0, 3.3),
                    ];
                    let tilt = |(a, b): (f32, f32)| {
                        if on {
                            (a, b)
                        } else {
                            (
                                10.0 + (a - 10.0) * 0.866 - (b - 10.0) * 0.5,
                                10.0 + (a - 10.0) * 0.5 + (b - 10.0) * 0.866,
                            )
                        }
                    };
                    for segment in head.windows(2) {
                        line(tilt(segment[0]), tilt(segment[1]));
                    }
                    line(tilt((10.0, 12.0)), tilt((10.0, 17.4)));
                }
                Icon::Sun => {
                    target.DrawEllipse(&oval(10.0, 10.0, 3.4), brush, 1.6, &self.stroke);
                    const D: f32 = std::f32::consts::FRAC_1_SQRT_2;
                    for (a, b) in [
                        (1., 0.),
                        (D, D),
                        (0., 1.),
                        (-D, D),
                        (-1., 0.),
                        (-D, -D),
                        (0., -1.),
                        (D, -D),
                    ] {
                        line(
                            (10. + 5.8 * a, 10. + 5.8 * b),
                            (10. + 7.6 * a, 10. + 7.6 * b),
                        );
                    }
                }
                Icon::Moon => {
                    let mut old = Matrix3x2::default();
                    target.GetTransform(&mut old);
                    target.SetTransform(&(Matrix3x2::translation(x, y) * old));
                    target.FillGeometry(&self.moon, brush, None);
                    target.SetTransform(&old);
                }
                Icon::Close => {
                    line((4.6, 4.6), (15.4, 15.4));
                    line((15.4, 4.6), (4.6, 15.4));
                }
                Icon::More => {
                    for cx in [4.5, 10.0, 15.5] {
                        target.FillEllipse(&oval(cx, 10.0, 1.35), brush);
                    }
                }
            }
        }
    }
}

impl App {
    pub(super) fn draw_icon(&self, icon: Icon, cx: f32, cy: f32, rgb: u32) {
        let brush = self.brush.as_ref().unwrap();
        unsafe {
            brush.SetColor(&color(rgb, 1.0));
        }
        self.icons.draw(
            self.target.as_ref().unwrap(),
            brush,
            icon,
            cx - 10.0,
            cy - 10.0,
        );
    }
}
