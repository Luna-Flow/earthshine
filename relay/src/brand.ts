// The Earthshine mark and wordmark as inline SVG, for the sign-in mail and
// the relay's pages. Their light colours are in the attributes; a page or a
// mail recolours them through the classes `es-mark-ring` (the ink) and
// `es-mark-moon` (the magenta moon).

/** Width over height of the wordmark's box. */
const WordmarkAspect = 1216 / 118;

const fmt = (value: number) => String(Math.round(value * 10) / 10);

/**
 * The app icon's mark without its tile (brand/mark-*.svg): the ring in the
 * tile's ink, the moon a deeper magenta than the icon's pink, which reads
 * faint on paper.
 */
export function mark(size: number): string {
  return (
    `<svg xmlns="http://www.w3.org/2000/svg" width="${size}" height="${size}" viewBox="189 189 646 646" aria-hidden="true">` +
    `<path class="es-mark-ring" d="M765.22 424.81 A267.82 267.82 0 1 1 599.19 258.78" fill="none" stroke="#121114" ` +
    `stroke-width="110.28"/><circle class="es-mark-moon" cx="701.05" cy="322.95" r="70.89" fill="#b5179e"/></svg>`
  );
}

/**
 * The EARTHSHINE wordmark, `height` pixels high, as brand/wordmark.py draws
 * it (regenerate both together). Its clip ids are fixed, so a document holds
 * it once.
 */
export function wordmark(height: number): string {
  return (
    `<svg xmlns="http://www.w3.org/2000/svg" width="${fmt(height * WordmarkAspect)}" height="${height}" viewBox="0 -9 1216 118" role="img" aria-label="Earthshine">` +
  `<defs><clipPath id="es-wm0"><rect x="0" y="-9" width="100" height="118"/></clipPath>` +
  `<clipPath id="es-wm1"><rect x="124" y="-9" width="100" height="118"/></clipPath>` +
  `<clipPath id="es-wm1c0"><polygon points="124,30 187.2,30 192.8,70 124,70"/></clipPath>` +
  `<clipPath id="es-wm2"><rect x="248" y="-9" width="100" height="118"/></clipPath>` +
  `<clipPath id="es-wm3"><rect x="372" y="-9" width="100" height="118"/></clipPath>` +
  `<clipPath id="es-wm4"><rect x="496" y="-9" width="100" height="118"/></clipPath>` +
  `<clipPath id="es-wm5"><rect x="620" y="-9" width="100" height="118"/></clipPath>` +
  `<clipPath id="es-wm6"><rect x="744" y="-9" width="100" height="118"/></clipPath>` +
  `<clipPath id="es-wm7"><rect x="868" y="-9" width="100" height="118"/></clipPath>` +
  `<clipPath id="es-wm8"><rect x="992" y="-9" width="100" height="118"/></clipPath>` +
  `<clipPath id="es-wm9"><rect x="1116" y="-9" width="100" height="118"/></clipPath></defs>` +
  `<g class="es-mark-ring" fill="none" stroke="#121114" stroke-width="18" stroke-linecap="round" stroke-miterlimit="20">` +
  `<path clip-path="url(#es-wm0)" d="M140 0L34 0A25 25 0 0 0 9 25L9 75A25 25 0 0 0 34 100L140 100 M9 50L140 50"/>` +
  `<path clip-path="url(#es-wm1)" d="M127.54 148.61L144.79 25.4A29.49 29.49 0 0 1 203.21 25.4L220.46 148.61"/>` +
  `<path clip-path="url(#es-wm1c0)" d="M145.35 50H210"/>` +
  `<path clip-path="url(#es-wm2)" d="M257 149L257 25A25 25 0 0 1 282 0L314 0 M314 0A25 25 0 0 1 314 50 M314 50L257 50 M314 50L353.48 145.99"/>` +
  `<path clip-path="url(#es-wm3)" d="M332 0L512 0 M422 0L422 149"/>` +
  `<path clip-path="url(#es-wm4)" d="M505 -40L505 149 M587 -40L587 149 M505 50L587 50"/>` +
  `<path clip-path="url(#es-wm5)" d="M760 0L654 0 M654 0A25 25 0 0 0 654 50 M654 50L686 50 M686 50A25 25 0 0 1 686 100 M686 100L580 100"/>` +
  `<path clip-path="url(#es-wm6)" d="M753 -40L753 149 M835 -40L835 149 M753 50L835 50"/>` +
  `<path clip-path="url(#es-wm7)" d="M828 0L1008 0 M828 100L1008 100 M918 0L918 100"/>` +
  `<path clip-path="url(#es-wm8)" d="M1001 149L1001 12A12 12 0 0 1 1024.06 7.35L1059.94 92.65A12 12 0 0 0 1083 88L1083 -40"/>` +
  `<path clip-path="url(#es-wm9)" d="M1256 0L1150 0A25 25 0 0 0 1125 25L1125 75A25 25 0 0 0 1150 100L1256 100 M1125 50L1256 50"/>` +
  `</g></svg>`
  );
}
