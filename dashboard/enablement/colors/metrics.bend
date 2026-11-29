import Base

type Color is Data:
  Color{lightness: F32, a: F32, b: F32, chroma: F32, hue: F32, luminance: F32, has_hue: Bool}

type Comparison is Data:
  Comparison{contrast: F32, distance: F32, hue_distance: F32, has_hue: Bool}

def linear(channel: U32) -> F32:
  +value = F32.div(U32.to_f32(channel), 255.0)
  Bool.pick(F32, F32.is_le(value, 0.04045),
    F32.div(value, 12.92),
    F32.pow(F32.div(F32.add(value, 0.055), 1.055), 2.4))

def weighted(r: F32, g: F32, b: F32, r_weight: F32, g_weight: F32, b_weight: F32) -> F32:
  F32.add(F32.add(F32.mul(r, r_weight), F32.mul(g, g_weight)), F32.mul(b, b_weight))

def cube_root(x: F32) -> F32:
  F32.pow(x, F32.div(1.0, 3.0))

def measure(red: U32, green: U32, blue: U32) -> Color:
  +r = linear(red)
  +g = linear(green)
  +b = linear(blue)
  +l = cube_root(weighted(r, g, b, 0.4122214708, 0.5363325363, 0.0514459929))
  +m = cube_root(weighted(r, g, b, 0.2119034982, 0.6806995451, 0.1073969566))
  +s = cube_root(weighted(r, g, b, 0.0883024619, 0.2817188376, 0.6299787005))
  +lightness = weighted(l, m, s, 0.2104542553, 0.7936177850, F32.neg(0.0040720468))
  +a = weighted(l, m, s, 1.9779984951, F32.neg(2.4285922050), 0.4505937099)
  +opponent_b = weighted(l, m, s, 0.0259040371, 0.7827717662, F32.neg(0.8086757660))
  +chroma = F32.hypot(a, opponent_b)
  +angle = F32.mul(F32.atan2(opponent_b, a), 57.2957795131)
  +hue = Bool.pick(F32, F32.is_lt(angle, 0.0), F32.add(angle, 360.0), angle)
  +luminance = weighted(r, g, b, 0.2126, 0.7152, 0.0722)
  Color{lightness, a, opponent_b, chroma, hue, luminance, F32.is_gt(chroma, 0.000004)}

def compare(first: Color, second: Color) -> Comparison:
  match first second:
    case Color{left_l, left_a, left_b, _, left_h, +left_y, left_has_hue} Color{right_l, right_a, right_b, _, right_h, +right_y, right_has_hue}:
      +contrast = F32.div(F32.add(F32.max(left_y, right_y), 0.05), F32.add(F32.min(left_y, right_y), 0.05))
      +distance = F32.hypot(F32.sub(left_l, right_l), F32.hypot(F32.sub(left_a, right_a), F32.sub(left_b, right_b)))
      +difference = F32.abs(F32.sub(left_h, right_h))
      +hue_distance = F32.min(difference, F32.sub(360.0, difference))
      Comparison{contrast, distance, hue_distance, Bool.and(left_has_hue, right_has_hue)}
