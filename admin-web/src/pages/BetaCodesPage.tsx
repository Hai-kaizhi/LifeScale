import { App as AntdApp, Button, Card, DatePicker, Descriptions, Form, Input, InputNumber, Modal, Popconfirm, Space, Table, Tag, Typography } from 'antd'
import dayjs from 'dayjs'
import { useCallback, useEffect, useState } from 'react'
import type { ReactElement } from 'react'
import { BizError } from '../shared/types/api'
import { deleteBetaCode, disableBetaCode, editBetaCode, enableBetaCode, generateBetaCodes, listBetaCodeRegisteredUsers, listBetaCodes, type AdminBetaCodeSummary } from '../features/betaCodes/betaCodesApi'
import type { AdminUserSummary } from '../features/users/usersApi'

interface GenerateForm {
  count: number
  maxUses: number
  expireAt?: dayjs.Dayjs
  remark?: string
}

interface EditForm {
  maxUses?: number
  expireAt?: dayjs.Dayjs
  remark?: string
}

/** 状态英文→中文映射 */
const STATUS_MAP: Record<string, { label: string; color: string }> = {
  AVAILABLE: { label: '可用', color: 'green' },
  DISABLED: { label: '已停用', color: 'red' },
  EXHAUSTED: { label: '已用尽', color: 'orange' },
  EXPIRED: { label: '已过期', color: 'default' },
}

/** 用户状态英文→中文映射（内测码详情用户列表用） */
const USER_STATUS_MAP: Record<string, { label: string; color: string }> = {
  ACTIVE: { label: '正常', color: 'green' },
  DISABLED: { label: '已禁用', color: 'red' },
  LOCKED: { label: '已锁定', color: 'orange' },
  DELETED: { label: '已删除', color: 'default' },
}

/**
 * 中台内测码管理页。
 *
 * 功能：生成、查询、编辑（上限/有效期/备注）、停用、删除。
 * 列表直接展示完整码值（不做掩码）。
 */
export function BetaCodesPage(): ReactElement {
  const { message } = AntdApp.useApp()
  const [genForm] = Form.useForm<GenerateForm>()
  const [editForm] = Form.useForm<EditForm>()
  const [codes, setCodes] = useState<AdminBetaCodeSummary[]>([])
  const [loading, setLoading] = useState(false)
  const [genOpen, setGenOpen] = useState(false)
  const [genSubmitting, setGenSubmitting] = useState(false)
  const [editOpen, setEditOpen] = useState(false)
  const [editSubmitting, setEditSubmitting] = useState(false)
  const [editingId, setEditingId] = useState<number | null>(null)
  const [detailOpen, setDetailOpen] = useState(false)
  const [detailLoading, setDetailLoading] = useState(false)
  const [detailCode, setDetailCode] = useState<AdminBetaCodeSummary | null>(null)
  const [registeredUsers, setRegisteredUsers] = useState<AdminUserSummary[]>([])

  const doList = useCallback(async () => {
    setLoading(true)
    try {
      const result = await listBetaCodes()
      setCodes(result)
    } catch (e) {
      message.error(e instanceof BizError ? e.message : '查询失败')
    } finally {
      setLoading(false)
    }
  }, [message])

  // 挂载时自动加载列表，避免刷新页面后表格为空、必须手动点「刷新」。
  useEffect(() => {
    void doList()
  }, [doList])

  const handleGenerate = async (): Promise<void> => {
    const values = await genForm.validateFields()
    setGenSubmitting(true)
    try {
      const body: { count: number; maxUses: number; expireAt?: string; remark?: string } = { count: values.count, maxUses: values.maxUses }
      if (values.expireAt) body.expireAt = values.expireAt.format('YYYY-MM-DDTHH:mm:ss')
      if (values.remark) body.remark = values.remark
      const result = await generateBetaCodes(body)
      const success = result.filter((r) => r.status !== 'FAILED').length
      const failure = result.filter((r) => r.status === 'FAILED').length
      if (failure > 0) {
        message.warning(`生成完成：成功 ${success} 个，失败 ${failure} 个`)
      } else {
        message.success(`已生成 ${success} 个内测码`)
      }
      setGenOpen(false)
      genForm.resetFields()
      await doList()
    } catch (e) {
      message.error(e instanceof BizError ? e.message : '生成失败')
    } finally {
      setGenSubmitting(false)
    }
  }

  const handleEdit = (record: AdminBetaCodeSummary): void => {
    setEditingId(record.id)
    const vals: EditForm = {}
    if (record.maxUses != null) vals.maxUses = record.maxUses
    if (record.gmtExpire) vals.expireAt = dayjs(record.gmtExpire)
    if (record.remark != null) vals.remark = record.remark
    editForm.setFieldsValue(vals)
    setEditOpen(true)
  }

  const handleEditSubmit = async (): Promise<void> => {
    if (editingId === null) return
    const values = await editForm.validateFields()
    setEditSubmitting(true)
    try {
      const body: { maxUses?: number; expireAt?: string; remark?: string } = {}
      if (values.maxUses !== undefined) body.maxUses = values.maxUses
      if (values.expireAt) body.expireAt = values.expireAt.format('YYYY-MM-DDTHH:mm:ss')
      if (values.remark !== undefined) body.remark = values.remark
      await editBetaCode(editingId, body)
      message.success('已修改')
      setEditOpen(false)
      await doList()
    } catch (e) {
      message.error(e instanceof BizError ? e.message : '修改失败')
    } finally {
      setEditSubmitting(false)
    }
  }

  const handleDisable = async (id: number | null): Promise<void> => {
    if (id === null) return
    try {
      await disableBetaCode(id)
      message.success('已停用')
      await doList()
    } catch (e) {
      message.error(e instanceof BizError ? e.message : '停用失败')
    }
  }

  const handleEnable = async (id: number | null): Promise<void> => {
    if (id === null) return
    try {
      await enableBetaCode(id)
      message.success('已启用')
      await doList()
    } catch (e) {
      message.error(e instanceof BizError ? e.message : '启用失败')
    }
  }

  const handleDelete = async (id: number | null): Promise<void> => {
    if (id === null) return
    try {
      await deleteBetaCode(id)
      message.success('已删除')
      await doList()
    } catch (e) {
      message.error(e instanceof BizError ? e.message : '删除失败')
    }
  }

  const handleDetail = async (record: AdminBetaCodeSummary): Promise<void> => {
    setDetailCode(record)
    setDetailOpen(true)
    setDetailLoading(true)
    setRegisteredUsers([])
    try {
      if (record.id === null) {
        message.warning('该内测码无 ID，无法查看详情')
        setDetailLoading(false)
        return
      }
      const users = await listBetaCodeRegisteredUsers(record.id)
      setRegisteredUsers(users)
    } catch (e) {
      message.error(e instanceof BizError ? e.message : '查询注册用户失败')
    } finally {
      setDetailLoading(false)
    }
  }

  const statusRender = (status: string) => {
    const s = STATUS_MAP[status] ?? { label: status, color: 'default' }
    return <Tag color={s.color}>{s.label}</Tag>
  }

  const userStatusRender = (status: string) => {
    const s = USER_STATUS_MAP[status] ?? { label: status, color: 'default' }
    return <Tag color={s.color}>{s.label}</Tag>
  }

  const columns = [
    { title: '内测码', dataIndex: 'code', width: 200, ellipsis: true },
    { title: '上限', dataIndex: 'maxUses', width: 70 },
    { title: '已用', dataIndex: 'usedCount', width: 70 },
    { title: '状态', dataIndex: 'status', width: 90, render: statusRender },
    {
      title: '备注',
      dataIndex: 'remark',
      width: 180,
      ellipsis: true,
      render: (v: string | null) => v ?? '-',
    },
    {
      title: '有效期',
      dataIndex: 'gmtExpire',
      width: 170,
      render: (v: string | null) => (v ? dayjs(v).format('YYYY-MM-DD HH:mm') : '永久'),
    },
    { title: '创建者', dataIndex: 'creator', width: 100 },
    {
      title: '创建时间',
      dataIndex: 'gmtCreate',
      width: 170,
      render: (v: string | null) => (v ? dayjs(v).format('YYYY-MM-DD HH:mm') : '-'),
    },
    {
      title: '操作',
      width: 240,
      fixed: 'right' as const,
      render: (_: unknown, record: AdminBetaCodeSummary) => (
        <Space size={0}>
          <Button size="small" type="link" onClick={() => { void handleDetail(record) }}>详情</Button>
          <Button size="small" type="link" onClick={() => { handleEdit(record) }}>编辑</Button>
          {record.status === 'AVAILABLE' && (
            <Popconfirm title="停用该内测码？" onConfirm={() => { void handleDisable(record.id) }}>
              <Button size="small" type="link" danger>停用</Button>
            </Popconfirm>
          )}
          {record.status === 'DISABLED' && (
            <Popconfirm title="启用该内测码？" onConfirm={() => { void handleEnable(record.id) }}>
              <Button size="small" type="link">启用</Button>
            </Popconfirm>
          )}
          <Popconfirm title="删除该内测码？" description="删除后不可恢复" onConfirm={() => { void handleDelete(record.id) }}>
            <Button size="small" type="link" danger>删除</Button>
          </Popconfirm>
        </Space>
      ),
    },
  ]

  return (
    <Card
      title="内测码管理"
      variant="borderless"
      style={{ borderRadius: 12 }}
      extra={
        <Space>
          <Button type="primary" onClick={() => { setGenOpen(true); genForm.resetFields() }}>生成内测码</Button>
          <Button onClick={() => void doList()} loading={loading}>刷新</Button>
        </Space>
      }
    >
      <Table<AdminBetaCodeSummary>
        rowKey="id"
        columns={columns}
        dataSource={codes}
        loading={loading}
        pagination={{ pageSize: 20 }}
        size="middle"
        scroll={{ x: 1280 }}
        locale={{ emptyText: '暂无内测码' }}
      />

      <Modal
        title="生成内测码"
        open={genOpen}
        onCancel={() => { setGenOpen(false) }}
        onOk={() => { void handleGenerate() }}
        confirmLoading={genSubmitting}
        destroyOnClose
      >
        <Form form={genForm} layout="vertical" initialValues={{ count: 1, maxUses: 1 }}>
          <Form.Item name="count" label="生成数量" rules={[{ required: true }]}>
            <InputNumber min={1} max={100} style={{ width: '100%' }} />
          </Form.Item>
          <Form.Item name="maxUses" label="每码使用上限（≥1）" rules={[{ required: true }]}>
            <InputNumber min={1} max={10000} style={{ width: '100%' }} />
          </Form.Item>
          <Form.Item name="expireAt" label="有效期（留空=永久）">
            <DatePicker showTime style={{ width: '100%' }} />
          </Form.Item>
          <Form.Item name="remark" label="备注">
            <Input maxLength={200} />
          </Form.Item>
        </Form>
      </Modal>

      <Modal
        title="编辑内测码"
        open={editOpen}
        onCancel={() => { setEditOpen(false) }}
        onOk={() => { void handleEditSubmit() }}
        confirmLoading={editSubmitting}
        destroyOnClose
      >
        <Form form={editForm} layout="vertical">
          <Form.Item name="maxUses" label="使用上限（≥1）">
            <InputNumber min={1} max={10000} style={{ width: '100%' }} />
          </Form.Item>
          <Form.Item name="expireAt" label="有效期（留空=永久）">
            <DatePicker showTime style={{ width: '100%' }} />
          </Form.Item>
          <Form.Item name="remark" label="备注">
            <Input maxLength={200} />
          </Form.Item>
        </Form>
      </Modal>

      <Modal
        title="内测码详情"
        width={860}
        open={detailOpen}
        onCancel={() => { setDetailOpen(false) }}
        footer={null}
        destroyOnClose
      >
        {detailCode !== null && (
          <>
            <Descriptions column={2} size="small" bordered style={{ marginBottom: 24 }}>
              <Descriptions.Item label="内测码" span={2}>
                <Typography.Text copyable>{detailCode.code ?? '-'}</Typography.Text>
              </Descriptions.Item>
              <Descriptions.Item label="状态">{statusRender(detailCode.status)}</Descriptions.Item>
              <Descriptions.Item label="使用情况">{detailCode.usedCount ?? 0} / {detailCode.maxUses ?? 0}</Descriptions.Item>
              <Descriptions.Item label="有效期">
                {detailCode.gmtExpire ? dayjs(detailCode.gmtExpire).format('YYYY-MM-DD HH:mm') : '永久'}
              </Descriptions.Item>
              <Descriptions.Item label="创建者">{detailCode.creator ?? '-'}</Descriptions.Item>
              <Descriptions.Item label="备注" span={2}>{detailCode.remark ?? '-'}</Descriptions.Item>
              <Descriptions.Item label="创建时间" span={2}>
                {detailCode.gmtCreate ? dayjs(detailCode.gmtCreate).format('YYYY-MM-DD HH:mm') : '-'}
              </Descriptions.Item>
            </Descriptions>
            <Typography.Title level={5}>注册用户（{registeredUsers.length}）</Typography.Title>
            <Table<AdminUserSummary>
              rowKey="id"
              size="small"
              loading={detailLoading}
              dataSource={registeredUsers}
              pagination={false}
              scroll={{ x: 820 }}
              locale={{ emptyText: '暂无用户通过此内测码注册' }}
              columns={[
                {
                  title: '用户ID',
                  dataIndex: 'userCode',
                  width: 120,
                  render: (v: string | null) => (v ? <Typography.Text copyable>{v}</Typography.Text> : '-'),
                },
                { title: '邮箱', dataIndex: 'email', width: 180, ellipsis: true, render: (v: string | null) => v ?? '-' },
                { title: '手机号', dataIndex: 'phone', width: 150, ellipsis: true, render: (v: string | null) => v ?? '-' },
                { title: '昵称', dataIndex: 'nickname', width: 110, ellipsis: true, render: (v: string | null) => v ?? '-' },
                { title: '状态', dataIndex: 'status', width: 90, render: userStatusRender },
                {
                  title: '注册时间',
                  dataIndex: 'gmtCreate',
                  width: 150,
                  render: (v: number | null) => (v ? dayjs(v).format('YYYY-MM-DD HH:mm') : '-'),
                },
              ]}
            />
          </>
        )}
      </Modal>
    </Card>
  )
}
