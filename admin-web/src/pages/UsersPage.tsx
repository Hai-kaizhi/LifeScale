import { App as AntdApp, Button, Card, Checkbox, Descriptions, Divider, Form, Input, InputNumber, Modal, Popconfirm, Progress, Space, Spin, Table, Tag, Typography } from 'antd'
import dayjs from 'dayjs'
import { useCallback, useEffect, useState } from 'react'
import type { ReactElement } from 'react'
import { BizError } from '../shared/types/api'
import { formatBytes } from '../shared/utils/formatBytes'
import { setVaultQuota } from '../features/sync/syncApi'
import {
  createUser,
  deleteUser,
  disableUser,
  enableUser,
  getUserDetail,
  searchUsers,
  unlockUser,
  updateUser,
  type AdminUserCreateBody,
  type AdminSyncDeviceSummary,
  type AdminUserDetail,
  type AdminUserSummary,
  type AdminUserUpdateBody,
} from '../features/users/usersApi'

const { Text } = Typography

interface SearchForm {
  userCode?: string
  email?: string
  phone?: string
}

interface CreateForm {
  email: string
  phone: string
  password: string
  nickname?: string
}

interface EditForm {
  nickname?: string
  phone?: string
  newPassword?: string
  /** 配额（MB），v0.4.1 R-156；留空表示不修改 */
  quotaMB?: number | null
  /** 清除配额覆盖（用全局默认） */
  clearOverride?: boolean
}

/** 状态英文→中文映射 */
const STATUS_MAP: Record<string, { label: string; color: string }> = {
  ACTIVE: { label: '正常', color: 'green' },
  DISABLED: { label: '已禁用', color: 'red' },
  LOCKED: { label: '已锁定', color: 'orange' },
}

/**
 * 中台用户管理页（R-141 + v0.4.1 R-156 配额配置）。
 *
 * ⚠️ 毕业条件 6：用户摘要不含正文/文件列表/内容搜索入口字段（仅展示身份与状态）。
 * 查询：按用户码/邮箱/手机号；操作：创建/编辑（含配额）/删除/禁用/启用/解锁。
 * 配额（R-156）：进度条展示已用/上限；配额是账号权益，不等同于设备已开启同步。
 */
export function UsersPage(): ReactElement {
  const { message } = AntdApp.useApp()
  const [searchForm] = Form.useForm<SearchForm>()
  const [createForm] = Form.useForm<CreateForm>()
  const [editForm] = Form.useForm<EditForm>()
  const [users, setUsers] = useState<AdminUserSummary[]>([])
  const [loading, setLoading] = useState(false)
  const [createOpen, setCreateOpen] = useState(false)
  const [createSubmitting, setCreateSubmitting] = useState(false)
  const [editOpen, setEditOpen] = useState(false)
  const [editSubmitting, setEditSubmitting] = useState(false)
  const [editingId, setEditingId] = useState<number | null>(null)
  const [detailOpen, setDetailOpen] = useState(false)
  const [detailLoading, setDetailLoading] = useState(false)
  const [detail, setDetail] = useState<AdminUserDetail | null>(null)

  const doSearch = useCallback(async () => {
    setLoading(true)
    try {
      // 至少一个查询条件；全空时后端返回全部用户。
      // exactOptionalPropertyTypes：仅收集有值的条件，避免显式 undefined
      const values = await searchForm.validateFields().catch(() => searchForm.getFieldsValue())
      const params: { userCode?: string; email?: string; phone?: string } = {}
      if (values.userCode?.trim()) params.userCode = values.userCode.trim()
      if (values.email?.trim()) params.email = values.email.trim()
      if (values.phone?.trim()) params.phone = values.phone.trim()
      const hasCond = params.userCode !== undefined || params.email !== undefined || params.phone !== undefined
      const result = await searchUsers(params)
      setUsers(result)
      if (hasCond && result.length === 0) {
        message.info('未找到匹配用户')
      }
    } catch (e) {
      message.error(e instanceof BizError ? e.message : '查询失败')
    } finally {
      setLoading(false)
    }
  }, [searchForm, message])

  // 挂载时自动加载列表
  useEffect(() => {
    void doSearch()
  }, [doSearch])

  const handleCreate = async (): Promise<void> => {
    const values = await createForm.validateFields()
    setCreateSubmitting(true)
    try {
      const body: AdminUserCreateBody = {
        email: values.email.trim(),
        phone: values.phone.trim(),
        password: values.password,
      }
      if (values.nickname) body.nickname = values.nickname.trim()
      const created = await createUser(body)
      message.success(`已创建用户（用户码：${created.userCode}）`)
      setCreateOpen(false)
      createForm.resetFields()
      await doSearch()
    } catch (e) {
      message.error(e instanceof BizError ? e.message : '创建失败')
    } finally {
      setCreateSubmitting(false)
    }
  }

  const handleEdit = (record: AdminUserSummary): void => {
    setEditingId(record.id)
    const vals: EditForm = {}
    if (record.nickname != null) vals.nickname = record.nickname
    if (record.phone != null) vals.phone = record.phone
    if (record.quotaOverride != null) {
      vals.quotaMB = Math.floor(record.quotaOverride / (1024 * 1024))
    }
    vals.clearOverride = false
    editForm.setFieldsValue(vals)
    setEditOpen(true)
  }

  const handleDetail = async (record: AdminUserSummary): Promise<void> => {
    setDetailOpen(true)
    setDetailLoading(true)
    setDetail(null)
    try {
      setDetail(await getUserDetail(record.id))
    } catch (e) {
      message.error(e instanceof BizError ? e.message : '用户详情加载失败')
      setDetailOpen(false)
    } finally {
      setDetailLoading(false)
    }
  }

  const handleEditSubmit = async (): Promise<void> => {
    if (editingId === null) return
    const values = await editForm.validateFields()
    setEditSubmitting(true)
    try {
      const body: AdminUserUpdateBody = {}
      if (values.nickname !== undefined) body.nickname = values.nickname
      if (values.phone !== undefined && values.phone.trim()) body.phone = values.phone.trim()
      if (values.newPassword !== undefined && values.newPassword) body.newPassword = values.newPassword
      await updateUser(editingId, body)

      // 配额属于账号权益，可在用户开启同步前预配置；不会改变同步开关。
      if (values.clearOverride) {
        await setVaultQuota(editingId, null)
      } else if (values.quotaMB != null && values.quotaMB > 0) {
        await setVaultQuota(editingId, Math.floor(values.quotaMB * 1024 * 1024))
      }
      message.success('已修改')
      setEditOpen(false)
      await doSearch()
    } catch (e) {
      message.error(e instanceof BizError ? e.message : '修改失败')
    } finally {
      setEditSubmitting(false)
    }
  }

  const handleDisable = async (id: number): Promise<void> => {
    try {
      await disableUser(id, '中台操作')
      message.success('已禁用')
      await doSearch()
    } catch (e) {
      message.error(e instanceof BizError ? e.message : '禁用失败')
    }
  }

  const handleEnable = async (id: number): Promise<void> => {
    try {
      await enableUser(id, '中台操作')
      message.success('已启用')
      await doSearch()
    } catch (e) {
      message.error(e instanceof BizError ? e.message : '启用失败')
    }
  }

  const handleUnlock = async (id: number): Promise<void> => {
    try {
      await unlockUser(id, '中台操作')
      message.success('已解锁')
      await doSearch()
    } catch (e) {
      message.error(e instanceof BizError ? e.message : '解锁失败')
    }
  }

  const handleDelete = async (id: number): Promise<void> => {
    try {
      await deleteUser(id, '中台操作')
      message.success('已删除')
      await doSearch()
    } catch (e) {
      message.error(e instanceof BizError ? e.message : '删除失败')
    }
  }

  const statusRender = (status: string) => {
    const s = STATUS_MAP[status] ?? { label: status, color: 'default' }
    return <Tag color={s.color}>{s.label}</Tag>
  }

  const syncStatusRender = (_: unknown, record: AdminUserSummary) => {
    const count = record.syncEnabledDeviceCount
    return count > 0 ? <Tag color="green">{count}台设备</Tag> : <Tag>未开启</Tag>
  }

  const quotaRender = (_: unknown, record: AdminUserSummary) => {
    const used = record.quotaUsed
    const limit = record.quotaLimit
    const percent = limit > 0 ? Math.min(100, (used / limit) * 100) : 0
    return (
      <div style={{ width: 150 }}>
        <Progress
          percent={percent}
          size="small"
          status={limit > 0 && used >= limit ? 'exception' : 'normal'}
          showInfo={false}
        />
        <Text type="secondary" style={{ display: 'block', fontSize: 11, lineHeight: 1.2, whiteSpace: 'nowrap' }}>
          {formatBytes(used)} / {formatBytes(limit)}
        </Text>
      </div>
    )
  }

  const columns = [
    {
      title: '用户ID',
      dataIndex: 'userCode',
      width: 130,
      render: (v: string | null) => (v ? <Text copyable>{v}</Text> : '-'),
    },
    { title: '邮箱', dataIndex: 'email', width: 200, ellipsis: true },
    {
      title: '手机号',
      dataIndex: 'phone',
      width: 150,
      render: (v: string | null) => v ?? '-',
    },
    {
      title: '昵称',
      dataIndex: 'nickname',
      width: 120,
      render: (v: string | null) => v ?? '-',
    },
    { title: '状态', dataIndex: 'status', width: 100, render: statusRender },
    {
      title: '云同步状态',
      dataIndex: 'syncAccountState',
      width: 105,
      render: syncStatusRender,
    },
    {
      title: '云端配额',
      dataIndex: 'quotaUsed',
      width: 175,
      render: quotaRender,
    },
    {
      title: '创建时间',
      dataIndex: 'gmtCreate',
      width: 170,
      render: (v: number | null) => (v ? dayjs(v).format('YYYY-MM-DD HH:mm') : '-'),
    },
    {
      title: '操作',
      width: 280,
      fixed: 'right' as const,
      render: (_: unknown, record: AdminUserSummary) => (
        <Space size={0}>
          <Button size="small" type="link" onClick={() => { void handleDetail(record) }}>详情</Button>
          <Button size="small" type="link" onClick={() => { handleEdit(record) }}>编辑</Button>
          {record.status !== 'DISABLED' && (
            <Popconfirm
              title="确认禁用该用户？"
              description="禁用后该用户登录会话立即失效、无法新登录；本地文件不受影响。"
              onConfirm={() => { void handleDisable(record.id) }}
            >
              <Button size="small" type="link" danger>禁用</Button>
            </Popconfirm>
          )}
          {record.status === 'DISABLED' && (
            <Popconfirm
              title="确认启用该用户？"
              onConfirm={() => { void handleEnable(record.id) }}
            >
              <Button size="small" type="link">启用</Button>
            </Popconfirm>
          )}
          {record.status === 'LOCKED' && (
            <Popconfirm
              title="确认解锁该用户？"
              onConfirm={() => { void handleUnlock(record.id) }}
            >
              <Button size="small" type="link">解锁</Button>
            </Popconfirm>
          )}
          <Popconfirm title="确认删除该用户？" description="删除并撤销全部会话，释放邮箱手机号" onConfirm={() => { void handleDelete(record.id) }}>
            <Button size="small" type="link" danger>删除</Button>
          </Popconfirm>
        </Space>
      ),
    },
  ]

  return (
    <Card
      title="用户管理"
      variant="borderless"
      style={{ borderRadius: 12 }}
      extra={
        <Space>
          <Button type="primary" onClick={() => { setCreateOpen(true); createForm.resetFields() }}>新增用户</Button>
          <Button onClick={() => void doSearch()} loading={loading}>刷新</Button>
        </Space>
      }
    >
      <Form form={searchForm} layout="inline" style={{ marginBottom: 16 }}>
        <Form.Item name="userCode"><Input placeholder="用户ID" allowClear /></Form.Item>
        <Form.Item name="email"><Input placeholder="邮箱" allowClear /></Form.Item>
        <Form.Item name="phone"><Input placeholder="手机号" allowClear /></Form.Item>
        <Form.Item><Button type="primary" onClick={() => void doSearch()} loading={loading}>查询</Button></Form.Item>
      </Form>
      <Table<AdminUserSummary>
        rowKey="id"
        columns={columns}
        dataSource={users}
        loading={loading}
        pagination={{ pageSize: 20 }}
        size="middle"
        scroll={{ x: 1400 }}
        locale={{ emptyText: '暂无用户' }}
      />

      <Modal
        title="用户详情"
        open={detailOpen}
        onCancel={() => { setDetailOpen(false) }}
        footer={<Button onClick={() => { setDetailOpen(false) }}>关闭</Button>}
        width={760}
        destroyOnHidden
      >
        <Spin spinning={detailLoading}>
          {detail ? <UserDetailContent detail={detail} /> : <div style={{ minHeight: 180 }} />}
        </Spin>
      </Modal>

      <Modal
        title="新增用户"
        open={createOpen}
        onCancel={() => { setCreateOpen(false) }}
        onOk={() => { void handleCreate() }}
        confirmLoading={createSubmitting}
        destroyOnHidden
      >
        <Form form={createForm} layout="vertical">
          <Form.Item name="email" label="邮箱" rules={[{ required: true, message: '请输入邮箱' }, { type: 'email', message: '邮箱格式不正确' }]}>
            <Input placeholder="user@example.com" />
          </Form.Item>
          <Form.Item name="phone" label="手机号" rules={[{ required: true, message: '请输入手机号' }]}>
            <Input placeholder="13812345678" />
          </Form.Item>
          <Form.Item name="password" label="初始密码（8~20位，含字母和数字）" rules={[{ required: true, message: '请输入密码' }, { min: 8, max: 20, message: '密码长度需为8~20字符' }]}>
            <Input.Password placeholder="Abcd1234xy" />
          </Form.Item>
          <Form.Item name="nickname" label="昵称（选填）">
            <Input placeholder="留空则默认" maxLength={64} />
          </Form.Item>
        </Form>
      </Modal>

      <Modal
        title="编辑用户"
        open={editOpen}
        onCancel={() => { setEditOpen(false) }}
        onOk={() => { void handleEditSubmit() }}
        confirmLoading={editSubmitting}
        destroyOnHidden
      >
        <Form form={editForm} layout="vertical">
          <Form.Item name="nickname" label="昵称">
            <Input maxLength={64} />
          </Form.Item>
          <Form.Item name="phone" label="手机号">
            <Input placeholder="留空则不修改" />
          </Form.Item>
          <Form.Item name="newPassword" label="重置密码（选填）" rules={[{ min: 8, max: 20, message: '密码长度需为8~20字符' }]}>
            <Input.Password placeholder="留空则不修改" />
          </Form.Item>
          <Form.Item name="quotaMB" label="配额（MB）" tooltip="可在用户开启同步前预配置；设置配额不会自动开启同步">
            <InputNumber min={1} style={{ width: '100%' }} placeholder="留空表示不修改" />
          </Form.Item>
          <Form.Item name="clearOverride" valuePropName="checked" tooltip="勾选后清除配额覆盖，恢复全局默认额度">
            <Checkbox>清除覆盖（用全局默认）</Checkbox>
          </Form.Item>
          <p style={{ color: '#999', fontSize: 12 }}>配额是账号可用容量；同步是否开启由各设备分别控制。</p>
        </Form>
      </Modal>
    </Card>
  )
}

function UserDetailContent({ detail }: { detail: AdminUserDetail }): ReactElement {
  const user = detail.user
  const count = user.syncEnabledDeviceCount
  const deviceColumns = [
    {
      title: '设备',
      dataIndex: 'deviceId',
      width: 285,
      render: (deviceId: string, record: AdminSyncDeviceSummary) => (
        <Space size={6}>
          <Tag>{platformLabel(record.platform)}</Tag>
          <Text copyable={{ text: deviceId }}>{shortDeviceId(deviceId)}</Text>
        </Space>
      ),
    },
    {
      title: '同步开关',
      dataIndex: 'enabled',
      width: 100,
      render: (enabled: boolean) => enabled ? <Tag color="green">已开启</Tag> : <Tag>已关闭</Tag>,
    },
    {
      title: '开启时间',
      dataIndex: 'enabledAt',
      width: 150,
      render: formatTime,
    },
    {
      title: '状态更新时间',
      dataIndex: 'lastSeenAt',
      width: 150,
      render: formatTime,
    },
  ]
  return (
    <>
      <Descriptions bordered size="small" column={2}>
        <Descriptions.Item label="用户ID"><Text copyable>{user.userCode}</Text></Descriptions.Item>
        <Descriptions.Item label="昵称">{user.nickname ?? '—'}</Descriptions.Item>
        <Descriptions.Item label="邮箱">{user.email ?? '—'}</Descriptions.Item>
        <Descriptions.Item label="手机号">{user.phone ?? '—'}</Descriptions.Item>
        <Descriptions.Item label="账号状态">{statusDetail(user.status)}</Descriptions.Item>
        <Descriptions.Item label="云同步">{count > 0 ? `${count}台设备` : '未开启'}</Descriptions.Item>
        <Descriptions.Item label="云端状态">{cloudStateLabel(user.syncAccountState)}</Descriptions.Item>
        <Descriptions.Item label="云端配额">{formatBytes(user.quotaUsed)} / {formatBytes(user.quotaLimit)}</Descriptions.Item>
        <Descriptions.Item label="额度来源">{user.quotaOverride == null ? '全局默认额度' : '账号覆盖额度'}</Descriptions.Item>
        <Descriptions.Item label="创建时间">{formatTime(user.gmtCreate)}</Descriptions.Item>
      </Descriptions>
      <Divider titlePlacement="start" plain>云同步设备</Divider>
      <Table<AdminSyncDeviceSummary>
        rowKey="deviceId"
        size="small"
        pagination={false}
        columns={deviceColumns}
        dataSource={detail.syncDevices}
        scroll={{ x: 680 }}
        locale={{ emptyText: '暂无开启记录' }}
      />
    </>
  )
}

function platformLabel(platform: string): string {
  if (platform === 'DESKTOP') return '桌面端'
  if (platform === 'ANDROID') return 'Android'
  return platform || '未知设备'
}

function shortDeviceId(deviceId: string): string {
  return deviceId.length <= 18 ? deviceId : `${deviceId.slice(0, 8)}…${deviceId.slice(-6)}`
}

function formatTime(value: number | null): string {
  return value ? dayjs(value).format('YYYY-MM-DD HH:mm') : '—'
}

function statusDetail(status: string): ReactElement {
  const item = STATUS_MAP[status] ?? { label: status, color: 'default' }
  return <Tag color={item.color}>{item.label}</Tag>
}

function cloudStateLabel(state: AdminUserSummary['syncAccountState']): string {
  if (state === 'CLOUD_READY') return '云端仓库已建立'
  if (state === 'CLEARED') return '云端数据已清除'
  if (state === 'DELETION_PENDING') return '云端数据清理中'
  return '从未建立云端仓库'
}
