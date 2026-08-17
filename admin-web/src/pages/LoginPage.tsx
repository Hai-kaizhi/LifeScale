import { Card, Typography } from 'antd'
import type { ReactElement } from 'react'
import { useLocation, useNavigate } from 'react-router-dom'
import { LoginForm } from '../features/auth/LoginForm'
import type { FromLocationState } from '../features/auth/RequireAuth'

const { Title, Paragraph } = Typography

/**
 * 登录页（v0.3.2）：居中卡片布局，两步真实登录（账号密码 + 二次邮箱验证码）。
 *
 * 登录成功后回跳到用户最初想访问的页面（RequireAuth 通过 location.state.from 携带），
 * 无 from 时回首页。
 */
export function LoginPage(): ReactElement {
  const navigate = useNavigate()
  const location = useLocation()
  const from = (location.state as FromLocationState | null)?.from?.pathname ?? '/'

  const handleLoginSuccess = (): void => {
    navigate(from, { replace: true })
  }

  return (
    <div
      style={{
        minHeight: '100vh',
        display: 'flex',
        alignItems: 'center',
        justifyContent: 'center',
        background: 'linear-gradient(135deg, #fafaf7 0%, #f5f2eb 100%)',
        padding: 24,
      }}
    >
      <Card
        style={{ width: '100%', maxWidth: 400, borderRadius: 12, boxShadow: '0 10px 32px rgb(43 38 32 / 8%)' }}
        variant="borderless"
        styles={{ body: { padding: '36px 32px 28px' } }}
      >
        <div style={{ textAlign: 'center', marginBottom: 28 }}>
          <Title level={3} style={{ marginBottom: 4, color: '#3d362f' }}>
            LifeScale 管理后台
          </Title>
          <Paragraph type="secondary" style={{ marginBottom: 0, fontSize: 13 }}>
            请使用管理员账号登录
          </Paragraph>
        </div>
        <LoginForm onSuccess={handleLoginSuccess} />
      </Card>
    </div>
  )
}
