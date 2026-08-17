import type { PropsWithChildren } from "react";
import { App as AntdApp, ConfigProvider, theme as antdTheme } from "antd";
import zhCN from "antd/locale/zh_CN";
import dayjs from "dayjs";
import customParseFormat from "dayjs/plugin/customParseFormat";
import isoWeek from "dayjs/plugin/isoWeek";
import "dayjs/locale/zh-cn";

// dayjs needs the customParseFormat plugin to read/write "HH:mm" via the format
// string, the isoWeek plugin for the ISO week tokens (`W`/`ww`，计划页的周选择器
// 用它格式化 "YYYY-WW"），and the zh-cn locale so any locale-aware rendering
// matches the app.
dayjs.extend(customParseFormat);
dayjs.extend(isoWeek);
dayjs.locale("zh-cn");

/**
 * Ant Design brand tokens, kept in lock-step with the hand-written design
 * tokens in `src/styles/global.css`. This is the single place that maps the
 * project's amber palette onto antd, so future full migration of Button / Modal
 * / Input onto antd will inherit a consistent look without per-component tweaks.
 *
 * 主题预留：后续实现暗色/多主题时，仅需在此处按主题切换
 * `algorithm`（defaultAlgorithm/darkAlgorithm）与 token 值，并配合
 * `global.css` 中 `[data-theme="dark"]` 的语义 token 覆盖层——
 * 计划页与其余页面均已只引用语义 token，无需逐组件改色。
 */
const THEME_TOKEN = {
  colorPrimary: "#d49166",
  colorInfo: "#3e7cb1",
  colorSuccess: "#3f8f5c",
  colorWarning: "#d98e2b",
  colorError: "#c0504d",
  colorTextBase: "#3d362f",
  colorBgBase: "#ffffff",
  borderRadius: 8,
  borderRadiusLG: 12,
  fontFamily:
    'Inter, "PingFang SC", "Microsoft YaHei", "Source Han Sans SC", sans-serif',
  // antd popups default to z-index ~1030; our hand-written Modal backdrop sits
  // at the same layer. Raise antd's base so the TimePicker panel always renders
  // above the modal content it floats over.
  zIndexBase: 1100,
  zIndexPopupBase: 1100,
} as const;

/**
 * Wrap the app (or a subtree) with the antd theme + Chinese locale. Components
 * rendered inside inherit the amber tokens via antd's CSS-variable layer — no
 * CSS import is required in antd v6.
 */
export function AppConfigProvider({
  children,
}: PropsWithChildren): JSX.Element {
  return (
    <ConfigProvider
      button={{ autoInsertSpace: false }}
      locale={zhCN}
      theme={{
        algorithm: antdTheme.defaultAlgorithm,
        token: THEME_TOKEN,
        components: {
          // antd v6: TimePicker shares the DatePicker component tokens.
          // The popup must sit above the modal body but below the modal
          // backdrop's stacking context when getPopupContainer anchors it
          // inside the modal.
          DatePicker: {
            zIndexPopup: 1150,
            borderRadius: 8,
            borderRadiusLG: 12,
            controlHeight: 38,
          },
        },
      }}
    >
      <AntdApp>{children}</AntdApp>
    </ConfigProvider>
  );
}
