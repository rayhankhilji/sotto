/** Terminal styling: bold and dim only, and none at all when the stream isn't a TTY or NO_COLOR is set. */
export interface Style {
  bold(text: string): string;
  dim(text: string): string;
}

export function styleFor(
  stream: { isTTY?: boolean },
  env: Record<string, string | undefined> = process.env,
): Style {
  const on = stream.isTTY === true && !env.NO_COLOR && env.TERM !== "dumb";
  const wrap = (open: string, close: string) => (text: string) =>
    on ? `\x1b[${open}m${text}\x1b[${close}m` : text;
  return { bold: wrap("1", "22"), dim: wrap("2", "22") };
}

/** A one-line status on stderr that rewrites itself; silent when stderr isn't a TTY. */
export function statusLine(stream: NodeJS.WriteStream) {
  const frames = ["⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏"];
  let text = "";
  let frame = 0;
  let timer: ReturnType<typeof setInterval> | undefined;
  const draw = () => {
    stream.write(`\r\x1b[2K\x1b[2m${frames[frame++ % frames.length]} ${text}\x1b[22m`);
  };
  return {
    set(next: string) {
      if (!stream.isTTY) return;
      text = next;
      if (!timer) timer = setInterval(draw, 80);
      draw();
    },
    clear() {
      if (timer) clearInterval(timer);
      timer = undefined;
      if (stream.isTTY && text) stream.write("\r\x1b[2K");
      text = "";
    },
  };
}
