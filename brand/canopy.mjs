// Control points from crown toward the lower scalloped edge, in a 100 unit artboard.
export const palettes = {
  light: ['#52DFCB', '#15B1F0', '#2563F1', '#2563F1'],
  dark: ['#73F1D1', '#3CCAFE', '#407FFF', '#70EBD5'],
  mono: ['#16191D', '#16191D', '#16191D', '#16191D'],
}
const port = [
  'M3 71 C3 48 16 29 36 22 Q40 21 37 25 C29 34 25 47 25 60 Q25 65 21 65 C16 65 12 69 8 74 Q3 80 3 71 Z',
  'M36 81 C31 64 30 46 38 36 Q40 34 39 39 C37 48 38 63 41 72 Q42 76 40 78 C39 79 39 81 39 82 Q38 87 36 81 Z',
  'M1 64 C1 41 17 23 36 19 Q39 18 37 21 C27 30 24 40 23 54 Q23 59 19 59 C14 59 10 63 6 68 Q1 74 1 64 Z',
]
const crown = [
  'M29 60 C29 40 39 18 50 18 C61 18 71 40 71 60 Q71 66 66 63 Q50 50 34 63 Q29 66 29 60 Z',
  'M44 71 C40 55 42 30 50 30 C58 30 60 55 56 71 Q55 76 53 74 Q50 71 47 74 Q45 76 44 71 Z',
  'M27 53 C27 34 38 15 50 15 C62 15 73 34 73 53 Q73 59 68 56 Q50 45 32 56 Q27 59 27 53 Z',
]
const parse = (s) => s.match(/\d+/g).map(Number)
const rounded = (n) => Math.round(n * 100) / 100
const ease = (t) => t * t * (3 - 2 * t)
function track(t, keys) {
  for (let i = 1; i < keys.length; i++) {
    const [end, b] = keys[i],
      [start, a] = keys[i - 1]
    if (t <= end) return a + (b - a) * ease(Math.max(0, (t - start) / (end - start)))
  }
  return keys.at(-1)[1]
}
function mixPath(paths, amount, flip = false, horizontal = amount) {
  const to = parse(paths[amount < 0 ? 1 : 2]),
    across = parse(paths[horizontal < 0 ? 1 : 2])
  let i = 0
  return paths[0].replace(/\d+/g, (n) => {
    let num = +n + (i % 2 === 0 ? (across[i] - n) * Math.abs(horizontal) : (to[i] - n) * Math.abs(amount))
    if (i % 2 === 0) num -= 4.5 * Math.max(0, horizontal - amount)
    if (flip && i % 2 === 0) num = 100 - num
    i++
    return rounded(num)
  })
}
export function shape(t = 0) {
  const bend = track(t, [
    [0, -14],
    [0.18, -14],
    [0.3, -8],
    [0.415, 3],
    [0.52, -2],
    [0.67, -20],
    [0.83, -12],
    [0.96, -14],
    [1, -14],
  ])
  const shift = track(t, [
    [0, 0],
    [0.18, 0],
    [0.28, -1],
    [0.42, 3.5],
    [0.62, -3.5],
    [0.81, 1.5],
    [0.98, 0],
    [1, 0],
  ])
  const width = track(t, [
    [0, 0],
    [0.18, 0],
    [0.26, 0.15],
    [0.414, -1],
    [0.45, -1],
    [0.625, 1],
    [0.76, -0.049],
    [0.89, 0.11],
    [0.985, 0],
    [1, 0],
  ])
  const lift = track(t, [
    [0, 0],
    [0.18, 0],
    [0.26, 0.15],
    [0.425, -1],
    [0.555, 1],
    [0.73, -0.095],
    [0.855, 0.1],
    [0.985, 0],
    [1, 0],
  ])
  const tip = track(t, [
    [0, 0],
    [0.18, 0],
    [0.26, 0.15],
    [0.395, -1],
    [0.435, -1],
    [0.6, 1],
    [0.755, -0.068],
    [0.88, 0.08],
    [0.985, 0],
    [1, 0],
  ])
  // The free dot trails the opening canopy. Keep it clear of the folded tips.
  const dot = {
    cx: rounded(
      track(t, [
        [0, 54],
        [0.2, 54],
        [0.42, 49],
        [0.56, 50],
        [0.73, 57],
        [0.87, 53],
        [1, 54],
      ]),
    ),
    cy: rounded(
      track(t, [
        [0, 76],
        [0.23, 76],
        [0.385, 95],
        [0.46, 95],
        [0.64, 70],
        [0.79, 78],
        [0.97, 76],
        [1, 76],
      ]),
    ),
    r: rounded(
      track(t, [
        [0, 9.4],
        [0.27, 9.4],
        [0.395, 6],
        [0.475, 6],
        [0.63, 9.8],
        [0.78, 9.4],
        [1, 9.4],
      ]),
    ),
  }
  return {
    dot,
    angle: rounded(bend),
    y: rounded(shift),
    d: [
      mixPath(port, width, false, 0.17 * width + 0.83 * lift),
      mixPath(crown, lift),
      mixPath(port, tip, true, 0.17 * tip + 0.83 * lift),
    ],
  }
}
export const seconds = 3.8
export const frames = Array.from({ length: 76 }, (_, i) => shape(i / 76))
export const artboard = '-3 -3 108 108'

export function render(colors, frame = frames[0], moving = false) {
  const data = moving ? [...frames, frames[0]] : []
  function animate(key, fn) {
    if (!moving) return ''
    const attrs = ['rotate', 'translate'].includes(key)
      ? 'animateTransform attributeName="transform" type="' + key + '"'
      : 'animate attributeName="' + key + '"'
    return (
      '<' +
      attrs +
      ' dur="' +
      seconds +
      's" repeatCount="indefinite" values="' +
      data.map(fn).join(';') +
      '"/>'
    )
  }
  const paths = frame.d
    .map(
      (d, i) =>
        '      <path id="' +
        ['left', 'crown', 'right'][i] +
        '" fill="' +
        colors[i] +
        '" d="' +
        d +
        '"' +
        (moving ? '>' + animate('d', (f) => f.d[i]) + '</path>' : '/>'),
    )
    .join('\n')
  const { cx, cy, r } = frame.dot
  const dot =
    '<circle id="dot" cx="' +
    cx +
    '" cy="' +
    cy +
    '" r="' +
    r +
    '" fill="' +
    colors[3] +
    '"' +
    (moving ? '>' + ['cx', 'cy', 'r'].map((k) => animate(k, (f) => f.dot[k])).join('') + '</circle>' : '/>')
  return (
    '  <g transform="translate(0 ' +
    frame.y +
    ')">' +
    animate('translate', (f) => '0 ' + f.y) +
    '\n    <g transform="rotate(' +
    frame.angle +
    ' 50 50)">' +
    animate('rotate', (f) => f.angle + ' 50 50') +
    '\n' +
    paths +
    '\n    </g>\n  </g>\n  ' +
    dot
  )
}

export function vector(theme, { tile = false, moving = false, frame = frames[0] } = {}) {
  const box = tile ? '-11 -11 124 124' : artboard
  const background = theme === 'dark' ? '#15212C' : '#FFFFFF'
  return (
    '<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="' +
    box +
    '">\n  <title>OpenSkydive</title>\n' +
    (tile ? '  <rect x="-11" y="-11" width="124" height="124" rx="28" fill="' + background + '"/>\n' : '') +
    render(palettes[theme], frame, moving) +
    '\n</svg>\n'
  )
}
