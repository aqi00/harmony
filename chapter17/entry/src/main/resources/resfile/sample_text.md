# 文本 Markdown 示例

本示例位于 `resources/resfile/sample_text.md`，运行时通过 `resourceDir` 读取，内容全部由文字构成。

## 标题层级

### 三级标题

#### 四级标题

## 段落与行内样式

这是普通段落，包含 **加粗**、*斜体*、~~删除线~~ 与 `行内代码`，以及一个 [链接](https://developer.huawei.com)。

## 列表

- 无序列表第一项
- 无序列表第二项
  - 嵌套的子项
- 无序列表第三项

1. 有序列表第一项
2. 有序列表第二项

- [x] 已完成的任务
- [ ] 未完成的任务

## 引用

> 这是一段引用。
> 引用的第二行。

## 表格

| 项目 | 说明 | 状态 |
| :--- | :---: | ---: |
| 解析 | 原生 ArkTS | 完成 |
| 渲染 | ArkUI | 完成 |

## 代码块

```typescript
export function add(a: number, b: number): number {
  return a + b;
}
```

---

以上为文本类 Markdown 的展示效果。
