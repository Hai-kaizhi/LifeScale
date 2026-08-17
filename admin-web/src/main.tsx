import 'dayjs/locale/zh-cn'

import { App as AntdApp, ConfigProvider, theme as antdTheme } from 'antd'
import zhCN from 'antd/locale/zh_CN'
import dayjs from 'dayjs'
import { StrictMode } from 'react'
import { createRoot } from 'react-dom/client'
import App from './App'
import './styles/global.css'

dayjs.locale('zh-cn')

/**
 * 顶层未捕获 Promise rejection 兜底。
 *
 * 正常路径下所有异步调用都已被 try/catch 覆盖（HTTP 拦截器抛 BizError、页面层 catch），
 * 这里只是防御性兜底：把任何遗漏到顶层的 rejection 显式落到控制台，避免静默失败、bug 被埋没。
 * 注意：此处位于 ConfigProvider 之外，不调用 antd 静态 message（样式会丢），仅做可见记录。
 */
window.addEventListener('unhandledrejection', (event: PromiseRejectionEvent) => {
  const reason: unknown = event.reason
  const message = reason instanceof Error ? reason.message : String(reason)
  console.error('[unhandledrejection]', message, reason)
})

/**
 * 中台主题 token（v0.3.2 与桌面端 antdSetup 对齐：暖琥珀主色 + 奶油底 + 深墨棕字）。
 * 中台在桌面基础上略清新：背景用奶油底 #fafaf7，主色 #d49166（与桌面 antd colorPrimary 一致）。
 */
export const THEME_TOKEN = {
  colorPrimary: '#d49166',
  colorInfo: '#3e7cb1',
  colorSuccess: '#3f8f5c',
  colorWarning: '#d98e2b',
  colorError: '#c0504d',
  colorTextBase: '#3d362f',
  colorBgBase: '#fafaf7',
  colorBgLayout: '#fafaf7',
  colorBgContainer: '#ffffff',
  borderRadius: 8,
  borderRadiusLG: 12,
  fontFamily:
    'Inter, "PingFang SC", "Microsoft YaHei", "Source Han Sans SC", sans-serif',
} as const

const rootElement = document.getElementById('root')
if (rootElement === null) {
  throw new Error('挂载点 #root 未找到，请检查 index.html')
}

createRoot(rootElement).render(
  <StrictMode>
    <ConfigProvider
      locale={zhCN}
      theme={{
        algorithm: antdTheme.defaultAlgorithm,
        token: THEME_TOKEN,
        components: {
          Layout: {
            headerBg: '#ffffff',
            bodyBg: '#fafaf7',
            siderBg: '#ffffff',
          },
          Menu: {
            itemBg: 'transparent',
            itemSelectedBg: '#fdf3ec',
            itemSelectedColor: '#b87a52',
            itemHoverBg: '#f5f2eb',
            subMenuItemBg: 'transparent',
          },
          Card: {
            colorBgContainer: '#ffffff',
          },
        },
      }}
    >
      <AntdApp>
        <App />
      </AntdApp>
    </ConfigProvider>
  </StrictMode>,
)
