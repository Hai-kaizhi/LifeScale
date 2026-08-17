import { App as AntdApp, Button, Card, DatePicker, Form, Input, Table, Tabs, Tag } from 'antd'
import type { Dayjs } from 'dayjs'
import { useCallback, useState } from 'react'
import type { ReactElement } from 'react'
import { BizError } from '../shared/types/api'
import { queryAdminActions, queryAuthEvents, type AdminActionSummary, type AdminAuthEventSummary } from '../features/audit/auditApi'

/**
 * 中台安全审计页（R-143）。
 *
 * 两个 Tab：认证事件（按用户/事件/时间筛选）+ 管理员操作（管理员处置可追溯）。
 * 审计详情脱敏（不含密码/验证码/令牌原文）。
 */
interface AuditQueryValues {
  userId?: string
  eventType?: string
  range?: [Dayjs, Dayjs] | null
}

interface AuditActionQueryValues {
  adminId?: string
  action?: string
  range?: [Dayjs, Dayjs] | null
}

interface AuditEventQueryParams {
  userId?: number
  eventType?: string
  startTime?: string
  endTime?: string
}

interface AuditActionQueryParams {
  adminId?: number
  action?: string
  startTime?: string
  endTime?: string
}

export function AuditPage(): ReactElement {
  const { message } = AntdApp.useApp()
  const [eventForm] = Form.useForm<AuditQueryValues>()
  const [actionForm] = Form.useForm<AuditActionQueryValues>()
  const [events, setEvents] = useState<AdminAuthEventSummary[]>([])
  const [actions, setActions] = useState<AdminActionSummary[]>([])
  const [loading, setLoading] = useState(false)

  const doQueryEvents = useCallback(async () => {
    const values = await eventForm.validateFields()
    setLoading(true)
    try {
      const params: AuditEventQueryParams = {}
      if (values.userId) params.userId = Number(values.userId)
      if (values.eventType) params.eventType = values.eventType
      if (values.range?.[0]) params.startTime = values.range[0].format('YYYY-MM-DDTHH:mm:ss')
      if (values.range?.[1]) params.endTime = values.range[1].format('YYYY-MM-DDTHH:mm:ss')
      const result = await queryAuthEvents(params)
      setEvents(result)
    } catch (e) {
      message.error(e instanceof BizError ? e.message : '查询失败')
    } finally {
      setLoading(false)
    }
  }, [eventForm, message])

  const doQueryActions = useCallback(async () => {
    const values = await actionForm.validateFields()
    setLoading(true)
    try {
      const params: AuditActionQueryParams = {}
      if (values.adminId) params.adminId = Number(values.adminId)
      if (values.action) params.action = values.action
      if (values.range?.[0]) params.startTime = values.range[0].format('YYYY-MM-DDTHH:mm:ss')
      if (values.range?.[1]) params.endTime = values.range[1].format('YYYY-MM-DDTHH:mm:ss')
      const result = await queryAdminActions(params)
      setActions(result)
    } catch (e) {
      message.error(e instanceof BizError ? e.message : '查询失败')
    } finally {
      setLoading(false)
    }
  }, [actionForm, message])

  const eventColumns = [
    { title: '时间', dataIndex: 'gmtCreate', width: 180 },
    { title: '事件', dataIndex: 'eventType' },
    { title: '用户ID', dataIndex: 'userId' },
    { title: '邮箱', dataIndex: 'email' },
    { title: 'IP', dataIndex: 'clientIp' },
    { title: '结果', dataIndex: 'result', render: (r: string) => <Tag color={r === 'SUCCESS' ? 'green' : 'red'}>{r}</Tag> },
    { title: '详情', dataIndex: 'detail', ellipsis: true },
  ]

  const actionColumns = [
    { title: '时间', dataIndex: 'gmtCreate', width: 180 },
    { title: '管理员', dataIndex: 'adminId', width: 100 },
    { title: '操作', dataIndex: 'action' },
    { title: '目标', dataIndex: 'target' },
    { title: '原因', dataIndex: 'reason', ellipsis: true },
    { title: '结果', dataIndex: 'result', render: (r: string) => <Tag color={r === 'SUCCESS' ? 'green' : 'orange'}>{r}</Tag> },
    { title: 'IP', dataIndex: 'clientIp' },
  ]

  return (
    <Card title="安全审计" variant="borderless" style={{ borderRadius: 12 }}>
      <Tabs
        items={[
          {
            key: 'events',
            label: '认证事件',
            children: (
              <>
                <Form form={eventForm} layout="inline" style={{ marginBottom: 16 }}>
                  <Form.Item name="userId"><Input placeholder="用户 ID" allowClear /></Form.Item>
                  <Form.Item name="eventType"><Input placeholder="事件类型" allowClear /></Form.Item>
                  <Form.Item name="range"><DatePicker.RangePicker showTime /></Form.Item>
                  <Form.Item><Button type="primary" onClick={() => void doQueryEvents()} loading={loading}>查询</Button></Form.Item>
                </Form>
                <Table<AdminAuthEventSummary>
                  rowKey="id"
                  columns={eventColumns}
                  dataSource={events}
                  loading={loading}
                  pagination={{ pageSize: 50 }}
                  size="small"
                />
              </>
            ),
          },
          {
            key: 'actions',
            label: '管理员操作',
            children: (
              <>
                <Form form={actionForm} layout="inline" style={{ marginBottom: 16 }}>
                  <Form.Item name="adminId"><Input placeholder="管理员 ID" allowClear /></Form.Item>
                  <Form.Item name="action"><Input placeholder="操作类型" allowClear /></Form.Item>
                  <Form.Item name="range"><DatePicker.RangePicker showTime /></Form.Item>
                  <Form.Item><Button type="primary" onClick={() => void doQueryActions()} loading={loading}>查询</Button></Form.Item>
                </Form>
                <Table<AdminActionSummary>
                  rowKey="id"
                  columns={actionColumns}
                  dataSource={actions}
                  loading={loading}
                  pagination={{ pageSize: 50 }}
                  size="small"
                />
              </>
            ),
          },
        ]}
      />
    </Card>
  )
}
