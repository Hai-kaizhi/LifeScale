import { LockOutlined, UserOutlined } from '@ant-design/icons'
import { ProForm, ProFormText } from '@ant-design/pro-components'
import { App as AntdApp } from 'antd'
import type { ReactElement } from 'react'
import { useState } from 'react'
import { BizError } from '../../shared/types/api'
import { useAdminSession } from '../../shared/auth/useAdminSession'
import { adminLogin } from './adminAuthApi'

interface LoginValues {
  username: string
  password: string
}

interface LoginFormProps {
  /** 登录成功后回调（由上层用 useNavigate 跳转，保持本组件职责单一）。 */
  onSuccess: () => void
}

/**
 * 中台登录表单（账号密码一步登录）。
 *
 * 输入管理员账号 + 密码，点击登录直接签发管理员令牌。
 * 失败统一提示"账号或密码错误"（不泄露账号存在性）。
 */
export function LoginForm({ onSuccess }: LoginFormProps): ReactElement {
  const { message } = AntdApp.useApp()
  const [submitting, setSubmitting] = useState(false)
  const [form] = ProForm.useForm<LoginValues>()

  const handleLogin = async (values: LoginValues): Promise<void> => {
    setSubmitting(true)
    try {
      const resp = await adminLogin(values.username, values.password)
      useAdminSession.setToken(resp.accessToken)
      useAdminSession.setProfile({ username: resp.username, role: '超级管理员' })
      message.success(`登录成功，欢迎 ${resp.username}`)
      onSuccess()
    } catch (e) {
      if (e instanceof BizError) {
        message.error(e.message)
      } else {
        message.error('登录失败，请稍后重试')
      }
    } finally {
      setSubmitting(false)
    }
  }

  return (
    <ProForm<LoginValues>
      form={form}
      onFinish={handleLogin}
      submitter={{
        searchConfig: { submitText: '登录' },
        resetButtonProps: false,
        submitButtonProps: { loading: submitting, block: true, size: 'large' },
      }}
      autoComplete="off"
    >
      <ProFormText
        name="username"
        fieldProps={{
          size: 'large',
          prefix: <UserOutlined />,
          placeholder: '请输入用户名',
          autoComplete: 'username',
        }}
        rules={[{ required: true, message: '请输入用户名' }]}
      />
      <ProFormText.Password
        name="password"
        fieldProps={{
          size: 'large',
          prefix: <LockOutlined />,
          placeholder: '请输入密码',
          autoComplete: 'current-password',
        }}
        rules={[{ required: true, message: '请输入密码' }]}
      />
    </ProForm>
  )
}
