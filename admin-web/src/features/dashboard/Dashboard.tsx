import {
  AuditOutlined,
  BellOutlined,
  DashboardOutlined,
  LogoutOutlined,
  SafetyCertificateOutlined,
  TeamOutlined,
  UserOutlined,
  LockOutlined,
  SettingOutlined,
  MenuOutlined,
  SafetyOutlined,
} from '@ant-design/icons'
import { ProLayout } from '@ant-design/pro-components'
import type { MenuDataItem } from '@ant-design/pro-components'
import { Alert, Card, Col, Dropdown, Row, Space, Statistic, Tag, Typography } from 'antd'
import type { ReactElement } from 'react'
import { Outlet, useLocation, useNavigate } from 'react-router-dom'
import { useAdminSession } from '../../shared/auth/useAdminSession'

const { Paragraph, Title, Text } = Typography

/**
 * 一级/二级菜单规划（v0.3.2 调整）。
 *
 * 分组逻辑：
 * - 运营管理：LifeScale App 终端用户与内测码运营（用户状态、内测码生成停用）
 * - 系统管理：中台自身管理（管理员账号、角色权限、菜单配置）—— v0.4 RBAC 预留，本期占位
 * - 安全管理：认证事件与审计追溯
 *
 * 两类用户清晰分离：终端用户（运营管）vs 中台管理员（系统管）。
 */
const MENU = [
  { path: '/', name: '概览', icon: <DashboardOutlined /> },
  {
    path: '/ops-group',
    name: '运营管理',
    icon: <TeamOutlined />,
    routes: [
      { path: '/users', name: '用户管理', icon: <UserOutlined /> },
      { path: '/beta-codes', name: '内测码管理', icon: <SafetyCertificateOutlined /> },
    ],
  },
  {
    path: '/system-group',
    name: '系统管理',
    icon: <SettingOutlined />,
    routes: [
      { path: '/admins', name: '管理员', icon: <UserOutlined /> },
      { path: '/roles', name: '角色管理', icon: <LockOutlined /> },
      { path: '/menus', name: '菜单管理', icon: <MenuOutlined /> },
    ],
  },
  {
    path: '/security-group',
    name: '安全管理',
    icon: <SafetyOutlined />,
    routes: [
      { path: '/audit', name: '认证审计', icon: <AuditOutlined /> },
    ],
  },
] as unknown as MenuDataItem[]

/** 概览看板（统计卡片 + 功能说明）。 */
function OverviewContent(): ReactElement {
  return (
    <div>
      <Row gutter={[16, 16]} style={{ marginBottom: 16 }}>
        <Col xs={24} sm={12} md={8}>
          <Card variant="borderless" style={{ borderRadius: 12 }}>
            <Statistic
              title="管理功能"
              value={4}
              suffix="个模块"
              prefix={<AuditOutlined style={{ color: '#d49166' }} />}
            />
            <Text type="secondary" style={{ fontSize: 12 }}>
              用户管理（含云同步配额）/ 内测码 / 认证审计 / 角色管理（预留）
            </Text>
          </Card>
        </Col>
        <Col xs={24} sm={12} md={8}>
          <Card variant="borderless" style={{ borderRadius: 12 }}>
            <Statistic
              title="安全基线"
              value="就绪"
              prefix={<SafetyCertificateOutlined style={{ color: '#3f8f5c' }} />}
            />
            <Text type="secondary" style={{ fontSize: 12 }}>
              JWT 鉴权 + 两步验证 + 操作审计 + 180 天保留
            </Text>
          </Card>
        </Col>
        <Col xs={24} sm={12} md={8}>
          <Card variant="borderless" style={{ borderRadius: 12 }}>
            <Statistic
              title="正文红线"
              value="已启用"
              prefix={<LockOutlined style={{ color: '#c0504d' }} />}
            />
            <Text type="secondary" style={{ fontSize: 12 }}>
              中台不提供任何用户仓库正文入口（毕业条件 6）
            </Text>
          </Card>
        </Col>
      </Row>

      <Card variant="borderless" style={{ borderRadius: 12 }}>
        <Title level={4} style={{ marginTop: 0 }}>
          <Space>
            <DashboardOutlined style={{ color: '#d49166' }} />
            中台概览
          </Space>
        </Title>
        <Paragraph>
          LifeScale 管理后台 v0.4.1。运营管理已启用用户管理（包含云同步配额）与内测码管理；
          系统管理（管理员/角色/菜单）为 v0.4 RBAC 预留；安全管理提供认证审计与强制撤销。
          请从左侧菜单进入对应功能。
        </Paragraph>
        <Row gutter={16}>
          <Col span={8}>
            <Card size="small" style={{ borderRadius: 8, background: '#fdf3ec' }} variant="borderless">
              <Text strong>运营管理</Text>
              <Paragraph style={{ marginBottom: 0, fontSize: 12, color: '#81766a' }}>
                终端用户状态管理（禁用/启用/解锁）、云同步配额设置、内测码生成与停用
              </Paragraph>
            </Card>
          </Col>
          <Col span={8}>
            <Card size="small" style={{ borderRadius: 8, background: '#eaf5ed' }} variant="borderless">
              <Text strong>系统管理</Text>
              <Paragraph style={{ marginBottom: 0, fontSize: 12, color: '#81766a' }}>
                中台管理员账号、角色权限、菜单配置（v0.4 即将上线）
              </Paragraph>
            </Card>
          </Col>
          <Col span={8}>
            <Card size="small" style={{ borderRadius: 8, background: '#eaf3fa' }} variant="borderless">
              <Text strong>安全管理</Text>
              <Paragraph style={{ marginBottom: 0, fontSize: 12, color: '#81766a' }}>
                认证事件查询、强制撤销会话、管理员操作审计
              </Paragraph>
            </Card>
          </Col>
        </Row>
        <Alert
          style={{ marginTop: 16, borderRadius: 8 }}
          type="warning"
          showIcon
          message="默认管理员账号：admin / admin123456（dev 预置）"
          description="生产环境请通过部署配置预置管理员，并修改默认密码。"
        />
      </Card>
    </div>
  )
}

export function Dashboard(): ReactElement {
  const navigate = useNavigate()
  const location = useLocation()
  const isOverview = location.pathname === '/'
  const profile = useAdminSession.getProfile()

  const handleLogout = (): void => {
    useAdminSession.clearToken()
    navigate('/login', { replace: true })
  }

  return (
    <ProLayout
      title="LifeScale 管理后台"
      logo={false}
      layout="mix"
      fixedHeader
      fixSiderbar
      menuDataRender={() => MENU}
      menuItemRender={(item, defaultDom) => (
        <a
          onClick={(e) => {
            e.preventDefault()
            if (item.path) {
              navigate(item.path)
            }
          }}
        >
          {defaultDom}
        </a>
      )}
      avatarProps={{
        src: undefined,
        size: 'small',
        title: profile?.username ?? '管理员',
        render: (_props, dom) => (
          <Dropdown
            menu={{
              items: [
                {
                  key: 'role',
                  label: (
                    <Space>
                      <Tag color="orange">{profile?.role ?? '超级管理员'}</Tag>
                      <Text type="secondary">{profile?.username ?? 'admin'}</Text>
                    </Space>
                  ),
                  disabled: true,
                },
                { type: 'divider' as const },
                {
                  key: 'logout',
                  icon: <LogoutOutlined />,
                  label: '退出登录',
                  onClick: handleLogout,
                },
              ],
            }}
          >
            {dom}
          </Dropdown>
        ),
      }}
      actionsRender={() => [
        <BellOutlined key="bell" />,
      ]}
    >
      {isOverview ? <OverviewContent /> : <Outlet />}
    </ProLayout>
  )
}
