import { Empty, Result } from 'antd'
import type { ReactElement } from 'react'
import { BrowserRouter, Navigate, Route, Routes } from 'react-router-dom'
import { RequireAuth } from './features/auth/RequireAuth'
import { Dashboard } from './features/dashboard/Dashboard'
import { LoginPage } from './pages/LoginPage'
import { UsersPage } from './pages/UsersPage'
import { BetaCodesPage } from './pages/BetaCodesPage'
import { AuditPage } from './pages/AuditPage'
import { ErrorBoundary } from './shared/error/ErrorBoundary'

/**
 * 中台 Web 根组件（v0.3.2 分组菜单路由）。
 *
 * 集中路由表：`/login` 公开；`/` 及其子路由由 `RequireAuth` 保护。
 * 概览内容由 Dashboard layout 内联渲染（index 路由渲染空 Fragment 避免双重 ProLayout）。
 * 系统管理（/admins /roles /menus）为 v0.4 RBAC 预留占位。
 */

/** v0.4 RBAC 预留占位通用组件。 */
function ComingSoon({ title, subtitle }: { title: string; subtitle: string }): ReactElement {
  return (
    <Result
      icon={<Empty description={`${title}（即将上线）`} />}
      title={title}
      subTitle={subtitle}
    />
  )
}

export default function App(): ReactElement {
  return (
    <ErrorBoundary>
      <BrowserRouter
        basename={import.meta.env.BASE_URL}
        future={{ v7_startTransition: true, v7_relativeSplatPath: true }}
      >
      <Routes>
        <Route path="/login" element={<LoginPage />} />
        <Route
          path="/"
          element={
            <RequireAuth>
              <Dashboard />
            </RequireAuth>
          }
        >
          <Route index element={<></>} />
          {/* 运营管理 */}
          <Route path="users" element={<UsersPage />} />
          <Route path="beta-codes" element={<BetaCodesPage />} />
          {/* 系统管理（v0.4 RBAC 预留） */}
          <Route path="admins" element={<ComingSoon title="管理员" subtitle="中台管理员账号管理将在 v0.4 团队协作阶段启用。" />} />
          <Route path="roles" element={<ComingSoon title="角色管理" subtitle="RBAC 多角色权限体系将在 v0.4 团队协作阶段启用。" />} />
          <Route path="menus" element={<ComingSoon title="菜单管理" subtitle="菜单顺序与可见性配置将在 v0.4 团队协作阶段启用。" />} />
          {/* 安全管理 */}
          <Route path="audit" element={<AuditPage />} />
        </Route>
        <Route path="*" element={<Navigate to="/" replace />} />
      </Routes>
    </BrowserRouter>
    </ErrorBoundary>
  )
}
