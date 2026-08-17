import { defineConfig } from 'vite'
import react from '@vitejs/plugin-react'

// 中台 Web 脚手架 Vite 配置：开发端口 1422，React 插件。
// 生产部署通常挂在反向代理的 /admin/ 子路径下：构建时 base 默认 /admin/（可用 VITE_BASE_PATH 覆盖），
// 开发模式保持根路径。
export default defineConfig(({ command }) => ({
  base: command === 'build' ? (process.env.VITE_BASE_PATH || '/admin/') : '/',
  plugins: [react()],
  server: {
    port: 1422,
    strictPort: true,
  },
  preview: {
    port: 1422,
    strictPort: true,
  },
  build: {
    // antd v6 + ProComponents 单包体积较大，调高阈值避免误报警告。
    chunkSizeWarningLimit: 2000,
  },
}))
