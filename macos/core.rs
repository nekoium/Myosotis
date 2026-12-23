//! Swift owns the opaque Ink pointer. All calls are synchronous, serial and non-reentrant.
#[path = "../src/document.rs"]
mod document;
#[path = "../src/stroke.rs"]
mod stroke;
use document::{Annotation, Document, Point, Rect, Tool};
use std::ffi::c_void;

#[repr(C)]
#[derive(Clone, Copy, Default)]
pub struct Area {
    left: f32,
    top: f32,
    right: f32,
    bottom: f32,
}

#[derive(Default)]
struct Cursor {
    epoch: u64,
    finished: usize,
    id: u64,
    segments: usize,
}
pub struct Ink {
    doc: Document,
    bounds: Rect,
    scale: f32,
    cursor: Cursor,
}

#[no_mangle]
pub extern "C" fn ink_new(width: f32, height: f32, scale: f32) -> Box<Ink> {
    Box::new(Ink {
        doc: Document::default(),
        bounds: Rect::between(Point::default(), Point::new(width, height)),
        scale,
        cursor: Cursor::default(),
    })
}
#[no_mangle]
pub extern "C" fn ink_free(_: Box<Ink>) {}
#[no_mangle]
pub extern "C" fn ink_area(i: &Ink) -> Area {
    let Rect {
        left,
        top,
        right,
        bottom,
    } = i.doc.selection.unwrap_or_default();
    Area {
        left,
        top,
        right,
        bottom,
    }
}
#[no_mangle]
pub extern "C" fn ink_select(i: &mut Ink, a: Area, blank: bool) {
    let r = Rect::between(Point::new(a.left, a.top), Point::new(a.right, a.bottom))
        .clamp(i.bounds)
        .rounded();
    if r.width() >= 1. && r.height() >= 1. {
        i.doc.select(r, blank)
    }
}
#[no_mangle]
pub extern "C" fn ink_blank(i: &Ink) -> bool {
    i.doc.blank
}
#[no_mangle]
pub extern "C" fn ink_edge(i: &Ink, x: f32, y: f32) -> u8 {
    i.doc
        .selection
        .map_or(0, |r| document::hit_edge(r, Point::new(x, y), 4. * i.scale))
}
#[no_mangle]
pub extern "C" fn ink_resize(i: &mut Ink, edge: u8, x: f32, y: f32) {
    if let Some(r) = i.doc.selection {
        i.doc.selection = Some(document::resize(r, edge, Point::new(x, y), i.bounds, 1.));
    }
}
fn pressure(p: f32) -> Option<f32> {
    (0.0..=1.0).contains(&p).then_some(p)
}
#[no_mangle]
pub extern "C" fn ink_begin(i: &mut Ink, tool: u32, x: f32, y: f32, p: f32, time: u32) {
    if let Some(&tool) = Tool::ALL.get(tool as usize) {
        i.doc.tool = tool;
        i.doc
            .begin_sample(Point::new(x, y), i.scale, pressure(p), time);
    }
}
#[no_mangle]
pub extern "C" fn ink_move(i: &mut Ink, x: f32, y: f32, p: f32, time: u32) {
    i.doc.update_sample(Point::new(x, y), pressure(p), time)
}
#[no_mangle]
pub extern "C" fn ink_finish(i: &mut Ink, discard: bool) {
    if discard {
        i.doc.active = None;
        if i.cursor.segments > 0 {
            i.doc.cache_epoch += 1;
        }
    } else {
        i.doc.finish()
    }
}
#[no_mangle]
pub extern "C" fn ink_history(i: &mut Ink, direction: i32) {
    match direction {
        -1 => i.doc.undo(),
        1 => i.doc.redo(),
        _ => i.doc.reset(),
    }
}
#[no_mangle]
pub extern "C" fn ink_invalidated(i: &mut Ink) -> bool {
    if i.cursor.epoch == i.doc.cache_epoch {
        return false;
    }
    i.cursor = Cursor {
        epoch: i.doc.cache_epoch,
        ..Default::default()
    };
    true
}

type Paint = extern "C" fn(*mut c_void, u32, f32, f32, f32, f32, f32, f32, usize);
fn render(a: &Annotation, start: usize, stable: bool, target: *mut c_void, paint: Paint) -> usize {
    let line = |p: Point, q: Point, w: f32, v: f32| {
        paint(target, a.tool as u32, p.x, p.y, q.x, q.y, w, v, a.number)
    };
    if let Some(s) = &a.stroke {
        let end = if stable {
            s.stable_segments()
        } else {
            s.nodes.len() - 1
        };
        if !stable && s.nodes.len() == 1 {
            let d = s.disk(0, true);
            line(d.point, d.point, d.radius * 2., d.radius * 2.);
        }
        for n in start..end {
            for pair in s.segment(n, !stable).windows(2) {
                let (p, q) = (pair[0], pair[1]);
                line(p.point, q.point, 2. * p.radius, 2. * q.radius);
            }
        }
        end
    } else {
        if !stable {
            line(a.points[0], *a.points.last().unwrap(), a.width, a.width);
        }
        0
    }
}
impl Cursor {
    fn start(&self, a: &Annotation) -> usize {
        if self.id == a.id {
            self.segments
        } else {
            0
        }
    }
}
#[no_mangle]
pub extern "C" fn ink_flush(i: &mut Ink, target: *mut c_void, paint: Paint) {
    let c = &mut i.cursor;
    for a in &i.doc.annotations[c.finished..] {
        render(a, c.start(a), false, target, paint);
        c.finished += 1;
    }
    if let Some(a) = &i.doc.active {
        c.segments = render(a, c.start(a), true, target, paint);
        c.id = a.id;
    } else {
        c.segments = 0;
    }
}
#[no_mangle]
pub extern "C" fn ink_preview(i: &Ink, target: *mut c_void, paint: Paint) {
    if let Some(a) = &i.doc.active {
        render(a, i.cursor.start(a), false, target, paint);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    extern "C" fn count(
        t: *mut c_void,
        _: u32,
        _: f32,
        _: f32,
        _: f32,
        _: f32,
        _: f32,
        _: f32,
        _: usize,
    ) {
        unsafe { *t.cast::<usize>() += 1 }
    }
    #[test]
    fn incremental_flush_and_history() {
        let mut i = ink_new(500., 500., 2.);
        ink_select(
            &mut i,
            Area {
                right: 500.,
                bottom: 500.,
                ..Default::default()
            },
            true,
        );
        ink_begin(&mut i, 0, 10., 10., -1., 0);
        let mut calls = 0usize;
        let t = std::ptr::addr_of_mut!(calls).cast();
        for n in 1..400 {
            ink_move(&mut i, n as f32 + 10., 10., -1., n);
            ink_flush(&mut i, t, count);
        }
        assert!((350..500).contains(&calls));
        let stable = calls;
        ink_preview(&i, t, count);
        assert!(calls > stable);
        let all = calls;
        calls = stable;
        ink_finish(&mut i, false);
        ink_flush(&mut i, t, count);
        assert_eq!(calls, all);
        ink_history(&mut i, -1);
        assert!(ink_invalidated(&mut i));
        ink_flush(&mut i, t, count);
        assert_eq!(calls, all);
        ink_history(&mut i, 1);
        assert!(ink_invalidated(&mut i));
        ink_flush(&mut i, t, count);
        assert_eq!(calls, 2 * all);
    }
}
