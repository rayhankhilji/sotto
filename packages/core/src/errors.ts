export type CompileErrorCode =
  /** Nothing was said (empty or only filler). */
  | "empty_utterance"
  /** The model call itself failed (network, auth, timeout, provider error). */
  | "model_failed"
  /** The model answered, twice, with something that isn't a usable intent. */
  | "intent_invalid"
  /** The caller aborted. */
  | "cancelled";

/** A failure the user can hit. `message` says what happened; `hint` says what to do next. */
export class CompileError extends Error {
  readonly code: CompileErrorCode;
  readonly hint: string;
  constructor(code: CompileErrorCode, message: string, hint: string, options?: { cause?: unknown }) {
    super(message, options);
    this.name = "CompileError";
    this.code = code;
    this.hint = hint;
  }
}
