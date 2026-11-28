import { OutlineItem } from '../markdown/MarkdownTypes';
import { themeColors } from '../common/SettingsStore';

/**
 * 目录 / 搜索结果面板。level 为 0 时按普通条目展示（用于搜索结果）。
 */
@Component
export struct TocSheet {
  @Prop items: OutlineItem[] = [];
  @Prop themeName: string = 'light';
  @Prop currentBlock: number = -1;
  onSelect: (blockIndex: number) => void = () => {
  };

  build() {
    Column() {
      if (this.items.length === 0) {
        Text('暂无可展示内容')
          .fontSize(14)
          .fontColor(themeColors(this.themeName).muted)
          .margin({ top: 24 })
      } else {
        List() {
          ForEach(this.items, (item: OutlineItem) => {
            ListItem() {
              Text(this.indent(item.level) + item.text)
                .width('100%')
                .fontSize(14)
                .fontColor(item.blockIndex === this.currentBlock ?
                  themeColors(this.themeName).link : themeColors(this.themeName).text)
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .padding({ left: 16, right: 16, top: 12, bottom: 12 })
            }
            .onClick(() => {
              this.onSelect(item.blockIndex);
            })
          }, (item: OutlineItem) => `${item.blockIndex}-${item.level}-${item.text}`)
        }
        .layoutWeight(1)
        .width('100%')
      }
    }
    .width('100%')
    .height('100%')
    .alignItems(HorizontalAlign.Start)
    .backgroundColor(themeColors(this.themeName).background)
  }

  private indent(level: number): string {
    if (level <= 1) {
      return '';
    }
    let prefix = '';
    for (let i = 1; i < level; i++) {
      prefix += '  ';
    }
    return prefix;
  }
}
