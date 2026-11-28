# 图文 Markdown 示例

本示例位于 `resources/resfile/sample_rich.md`，图片 `sample_image.png` 与文档同目录，按相对路径引用。

![示例图片](sample_image.png)

## 图文混排

Markdown 使用 `![alt](path)` 语法插入图片，本例按相对路径解析到 `resourceDir` 下的同名图片。

> 引用块中同样可以包含 **加粗**、*斜体* 与 `行内代码`。

## 组合排版

1. 打开上方按钮载入示例
2. 查看图片与文字混排效果
3. 使用「目录」快速跳转
4. 使用「搜索」定位关键字

| 能力 | 是否支持 | 备注 |
| :--- | :---: | ---: |
| 标题 | 是 | 1-6 级 |
| 列表 | 是 | 含任务框 |
| 图片 | 是 | 本地相对路径 |
| 表格 | 是 | 支持对齐 |

```typescript
function greet(name: string): string {
  return 'Hello, ' + name;
}
```

---

图片与文字组合展示结束。
