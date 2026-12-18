// Viewport specs for bin/ux-probe.mjs --viewports. The probe's built-in sizes stay the default
// (mobile 390x844, tablet 768x1024, desktop 1440x900); a project whose mobile target is 360
// or whose desktop is 1366 passes its own. Pure: the probe imports it and a check parses with it.
//
// One comma-separated list; each entry is one of
//   mobile | tablet | desktop        a built-in name, with its default size
//   360 | 1366                       a width: the name is the class it falls in (<= 600 mobile,
//                                    <= 1024 tablet, else desktop), the height that class's default
//   360x780                          width x height, named the same way
//   mobile=360x780 | mobile=360      an explicit name (any `[a-z][a-z0-9-]*`), so a probe that
//                                    filters on `viewports: ['mobile']` still matches
// The names matter: the built-in links probe runs on `desktop`, and site probes list viewports
// by name. Two entries that end up with the same name are refused, not silently merged.

export const DEFAULT_VIEWPORTS = {
  mobile: { width: 390, height: 844 },
  tablet: { width: 768, height: 1024 },
  desktop: { width: 1440, height: 900 },
};

const MIN = 200;
const MAX = 4000;

function className(width) {
  if (width <= 600) return 'mobile';
  if (width <= 1024) return 'tablet';
  return 'desktop';
}

function size(text, fallbackHeight, entry) {
  const m = /^(\d{3,4})(?:x(\d{3,4}))?$/i.exec(text);
  if (!m) throw new Error(`viewport "${entry}": expected <width>, <width>x<height>, or a name (mobile, tablet, desktop)`);
  const width = Number(m[1]);
  const height = m[2] ? Number(m[2]) : fallbackHeight;
  for (const [label, value] of [['width', width], ['height', height]]) {
    if (value < MIN || value > MAX) throw new Error(`viewport "${entry}": ${label} ${value} is outside ${MIN}-${MAX}`);
  }
  return { width, height };
}

// Returns { names: [..], sizes: { name: {width, height} } }; throws an Error with a message
// that names the offending entry.
export function parseViewports(list) {
  const entries = (Array.isArray(list) ? list : String(list).split(',')).map((s) => s.trim()).filter(Boolean);
  if (!entries.length) throw new Error('--viewports is empty');
  const names = [];
  const sizes = {};
  for (const entry of entries) {
    let name;
    let dims;
    const eq = entry.indexOf('=');
    if (eq !== -1) {
      name = entry.slice(0, eq).trim();
      if (!/^[a-z][a-z0-9-]*$/.test(name)) throw new Error(`viewport "${entry}": a name is lower case letters, digits and "-", starting with a letter`);
      dims = size(entry.slice(eq + 1).trim(), (Object.hasOwn(DEFAULT_VIEWPORTS, name) ? DEFAULT_VIEWPORTS[name] : DEFAULT_VIEWPORTS.mobile).height, entry);
    } else if (Object.hasOwn(DEFAULT_VIEWPORTS, entry)) {
      name = entry;
      dims = { ...DEFAULT_VIEWPORTS[entry] };
    } else {
      const width = Number((/^(\d+)/.exec(entry) || [])[1]);
      name = className(width);
      dims = size(entry, DEFAULT_VIEWPORTS[name].height, entry);
    }
    if (Object.hasOwn(sizes, name)) throw new Error(`viewport "${entry}": the name "${name}" is already used by ${sizes[name].width}x${sizes[name].height}; name one of them, for example tablet=${dims.width}x${dims.height}`);
    names.push(name);
    sizes[name] = dims;
  }
  return { names, sizes };
}
