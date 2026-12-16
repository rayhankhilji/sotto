/**
 * Sotto's own UI icons (DIRECTION-v3 §12): 20 pt line icons on a 20 × 20 grid, 1.6 pt stroke, round caps and joins,
 * drawn on the Settle mark's curve language (the dictation icon is the mark itself; corners are 1.5 pt radii;
 * terminals are round). Stroked, never filled; a dot is a tiny circle the stroke closes.
 * `bun design/icons/make-icons.ts` turns these into SVGs, a sprite, SwiftUI paths and the icon sheet.
 */

const dot = (x: number, y: number) => `M${x - 0.35} ${y}a.35 .35 0 1 0 .7 0a.35 .35 0 1 0 -.7 0`;
const circle = (x: number, y: number, r: number) =>
  `M${x - r} ${y}a${r} ${r} 0 1 0 ${2 * r} 0a${r} ${r} 0 1 0 ${-2 * r} 0`;
/** Rounded rectangle, corner radius r. */
const rrect = (x: number, y: number, w: number, h: number, r = 1.5) =>
  `M${x + r} ${y}h${w - 2 * r}a${r} ${r} 0 0 1 ${r} ${r}v${h - 2 * r}a${r} ${r} 0 0 1 ${-r} ${r}h${-(w - 2 * r)}a${r} ${r} 0 0 1 ${-r} ${-r}v${-(h - 2 * r)}a${r} ${r} 0 0 1 ${r} ${-r}z`;

/** The Settle mark (design/logo), scaled into the icon grid: its wave, and its point as a dot. */
const SETTLE = "M2.88 10C4.05 2.95 6.4 2.95 7.58 10C8.31 14.11 9.93 14.11 10.81 10L12.28 10";

export const UI_ICONS: Record<string, { d: string; use: string }> = {
  home: {
    d: "M3.5 9.2L10 3.8L16.5 9.2V15.5a1.5 1.5 0 0 1 -1.5 1.5H5a1.5 1.5 0 0 1 -1.5 -1.5ZM8.2 17V12.8a1.8 1.8 0 0 1 3.6 0V17",
    use: "Sidebar: Home",
  },
  agents: { d: `${rrect(2, 4, 16, 12)}M5.6 8.2l2.3 1.9l-2.3 1.9M10 12.3h4.2`, use: "Sidebar: Agents" },
  lexicon: {
    d: "M10 5.4C8.2 4.1 5.6 3.7 3 4.1V15.3C5.6 14.9 8.2 15.3 10 16.6C11.8 15.3 14.4 14.9 17 15.3V4.1C14.4 3.7 11.8 4.1 10 5.4ZM10 5.4V16.6",
    use: "Sidebar: Lexicon",
  },
  shortcuts: {
    d: "M7.4 7.4V5.5a1.9 1.9 0 1 0 -1.9 1.9H12.6a1.9 1.9 0 1 0 -1.9 -1.9V14.5a1.9 1.9 0 1 0 1.9 -1.9H5.5a1.9 1.9 0 1 0 1.9 1.9Z",
    use: "Sidebar: Shortcuts",
  },
  general: {
    d: `M3 6.5H5M9 6.5H17${circle(7, 6.5, 2)}M3 13.5H11M15 13.5H17${circle(13, 13.5, 2)}`,
    use: "Settings: General",
  },
  dictation: { d: `${SETTLE}${dot(16.2, 10)}`, use: "Settings: Dictation (the Settle mark)" },
  models: {
    d: `${rrect(5, 5, 10, 10, 2)}M8 2.8V5M12 2.8V5M8 15V17.2M12 15V17.2M2.8 8H5M2.8 12H5M15 8H17.2M15 12H17.2M7.6 10.6C8 9 8.9 9 9.3 10.4C9.7 11.6 10.4 11.6 10.8 10.4L12.4 10.4`,
    use: "Settings: Models",
  },
  privacy: {
    d: `M6.6 8.8V6.8a3.4 3.4 0 0 1 6.8 0V8.8${rrect(4.5, 8.8, 11, 8, 1.8)}${dot(10, 12.6)}`,
    use: "Settings: Context & privacy",
  },
  account: {
    d: `${circle(10, 10, 7.4)}${circle(10, 8.3, 2.5)}M5.4 15.3C6.5 13.7 8.1 12.9 10 12.9C11.9 12.9 13.5 13.7 14.6 15.3`,
    use: "Settings: Account",
  },
  microphone: {
    d: "M7.5 5.8a2.5 2.5 0 0 1 5 0V9.8a2.5 2.5 0 0 1 -5 0ZM4.8 9.8a5.2 5.2 0 0 0 10.4 0M10 15V17.2",
    use: "Set-up: microphone",
  },
  accessibility: {
    d: "M5.2 3.6V14.6L8.2 11.9L10.3 16.4L12.3 15.5L10.2 11.1L14.4 10.9Z",
    use: "Set-up: Accessibility (the pointer it lets Sotto see)",
  },
  connect: {
    d: "M8 12L12 8M9.1 5.7l1.3 -1.3a3 3 0 0 1 4.2 4.2l-1.3 1.3M10.9 14.3l-1.3 1.3a3 3 0 0 1 -4.2 -4.2l1.3 -1.3",
    use: "Set-up: connect an agent",
  },
  keyboard: {
    d: `${rrect(2, 5, 16, 10, 1.8)}${dot(5.5, 8.4)}${dot(8.5, 8.4)}${dot(11.5, 8.4)}${dot(14.5, 8.4)}M6.6 11.8H13.4`,
    use: "Set-up: the shortcut",
  },
  copy: {
    d: `${rrect(7, 7, 10, 10, 1.6)}M13 7V4.6A1.6 1.6 0 0 0 11.4 3H4.6A1.6 1.6 0 0 0 3 4.6V11.4A1.6 1.6 0 0 0 4.6 13H7`,
    use: "History, card: Copy",
  },
  insert: { d: "M10 3V11.6M6.8 8.4L10 11.6L13.2 8.4M4 16H16", use: "History: Insert again" },
  retry: { d: "M15.7 8.3A6 6 0 1 0 15.5 12.4M15.9 4.2V8.4H11.7", use: "Card: write it again" },
  more: { d: `${dot(4.8, 10)}${dot(10, 10)}${dot(15.2, 10)}`, use: "History: the ⋯ menu" },
  said: {
    d: "M4.6 4.5H15.4a1.6 1.6 0 0 1 1.6 1.6V12.1a1.6 1.6 0 0 1 -1.6 1.6H9.2L6 16.4V13.7H4.6A1.6 1.6 0 0 1 3 12.1V6.1A1.6 1.6 0 0 1 4.6 4.5ZM6.4 9.4C7 7.8 7.9 7.8 8.4 9.2C8.9 10.5 9.7 10.5 10.2 9.2L13.6 9.2",
    use: "Card: insert as said",
  },
  close: { d: "M5.5 5.5L14.5 14.5M14.5 5.5L5.5 14.5", use: "Overlay: close" },
  chevronLeft: { d: "M12.2 4.5L6.7 10L12.2 15.5", use: "Overlay: previous prompt" },
  chevronRight: { d: "M7.8 4.5L13.3 10L7.8 15.5", use: "Overlay: next prompt" },
  chevronDown: { d: "M4.5 7.4L10 12.9L15.5 7.4", use: "History: expand" },
  tab: { d: "M3 10H13.6M10.2 6.6L13.6 10L10.2 13.4M17 5.4V14.6", use: "Overlay: another agent" },
  returnKey: { d: "M16 4.5V9.6A2 2 0 0 1 14 11.6H4.6M8 8.2L4.6 11.6L8 15", use: "Overlay: insert" },
  check: { d: "M4.4 10.6L8.2 14.3L15.6 6", use: "Set-up: done; Copied" },
  search: { d: `${circle(8.6, 8.6, 5.2)}M12.4 12.4L16.6 16.6`, use: "History: search" },
  download: {
    d: "M10 3.4V11.6M6.8 8.4L10 11.6L13.2 8.4M3.6 12.4V14.6a1.8 1.8 0 0 0 1.8 1.8H14.6a1.8 1.8 0 0 0 1.8 -1.8V12.4",
    use: "Settings: download a model",
  },
  history: { d: `${circle(10, 10, 7.2)}M10 6.2V10L12.8 11.8`, use: "Home: History" },
  trash: {
    d: "M3.8 5.8H16.2M7.8 5.8V4.2H12.2V5.8M5.5 5.8L6.3 15.6A1.6 1.6 0 0 0 7.9 17H12.1A1.6 1.6 0 0 0 13.7 15.6L14.5 5.8",
    use: "History: delete",
  },
  filter: { d: "M3.4 5.8H16.6M5.8 10H14.2M8.4 14.2H11.6", use: "History: filters" },
  plus: { d: "M10 4.4V15.6M4.4 10H15.6", use: "Lexicon: add a term" },
  external: {
    d: "M11.2 3.6H16.4V8.8M16.4 3.6L9.6 10.4M14 11.6V15.4A1.6 1.6 0 0 1 12.4 17H4.6A1.6 1.6 0 0 1 3 15.4V7.6A1.6 1.6 0 0 1 4.6 6H8.4",
    use: "Open in the app",
  },
  play: { d: "M7 4.6L15.2 10L7 15.4Z", use: "Error card, Settings: play the recording" },
  branch: {
    d: `${circle(6, 4.8, 1.8)}${circle(6, 15.2, 1.8)}${circle(14, 6.6, 1.8)}M6 6.6V13.4M14 8.4C14 11.4 11.2 11.8 8.6 12.4C7.4 12.7 6.4 13.1 6 13.6`,
    use: "Set-up: connect a repository",
  },
  textCursor: {
    d: "M7.4 3.6C8.8 3.6 10 4.3 10 5.8V14.2C10 15.7 11.2 16.4 12.6 16.4M12.6 3.6C11.2 3.6 10 4.3 10 5.8M10 14.2C10 15.7 8.8 16.4 7.4 16.4M8 10H12",
    use: "Overlay: where the text goes",
  },
  app: { d: `${rrect(3.4, 3.4, 13.2, 13.2, 3.4)}`, use: "History: an app with no icon" },
  warning: {
    d:
      "M8.6 4.2a1.6 1.6 0 0 1 2.8 0L17 14.2a1.6 1.6 0 0 1 -1.4 2.4H4.4A1.6 1.6 0 0 1 3 14.2ZM10 8.4V11.4" +
      dot(10, 13.9),
    use: "Error card",
  },
  stop: { d: rrect(5.4, 5.4, 9.2, 9.2, 2), use: "Error card: stop the recording" },
};
