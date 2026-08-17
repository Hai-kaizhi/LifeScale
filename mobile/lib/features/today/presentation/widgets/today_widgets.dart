// 今日页通用组件已抽离到共享层（v0.2.2：知识库/回看/搜索/回收站复用）。
// 本文件保留 re-export，既有今日页 import 路径无需改动。
export '../../../../shared/widgets/app_widgets.dart'
    show
        GlassPanel,
        PanelTitle,
        InlineEmpty,
        SkeletonCards,
        SkeletonLine,
        StatePanel,
        categoryColor,
        categoryLabel;
