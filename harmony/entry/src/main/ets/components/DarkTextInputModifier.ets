import { TextInputModifier } from '@kit.ArkUI';

/** Explicit colors keep user-entered text readable on the app's dark surfaces. */
export class DarkTextInputModifier extends TextInputModifier {
  applyNormalAttribute(instance: TextInputAttribute): void {
    instance.fontColor('#F1F5FA')
      .placeholderColor('#91A2BA')
      .caretColor('#28D7D0')
      .backgroundColor('#151F30');
  }
}

export const DARK_TEXT_INPUT: DarkTextInputModifier = new DarkTextInputModifier();
