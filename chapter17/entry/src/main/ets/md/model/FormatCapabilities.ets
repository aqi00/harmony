/**
 * 格式能力位，对应 Android 端 FormatCapabilities。
 * 默认全部为 false，与 Android data class 默认值一致。
 */
export class FormatCapabilities {
  readonly hasHeadings: boolean;
  readonly hasRawView: boolean;
  readonly isMonospaced: boolean;
  readonly hasEditorPreview: boolean;
  readonly hasFormattingToolbar: boolean;

  constructor(hasHeadings: boolean = false, hasRawView: boolean = false, isMonospaced: boolean = false,
    hasEditorPreview: boolean = false, hasFormattingToolbar: boolean = false) {
    this.hasHeadings = hasHeadings;
    this.hasRawView = hasRawView;
    this.isMonospaced = isMonospaced;
    this.hasEditorPreview = hasEditorPreview;
    this.hasFormattingToolbar = hasFormattingToolbar;
  }
}
