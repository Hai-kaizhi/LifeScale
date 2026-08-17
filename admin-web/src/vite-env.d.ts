/// <reference types="vite/client" />

interface ImportMetaEnv {
  /** 后端 API 基础地址，由 Vite 注入（RINF208-6）。 */
  readonly VITE_API_BASE_URL?: string
}

interface ImportMeta {
  readonly env: ImportMetaEnv
}
