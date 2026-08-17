import { Button, Result } from 'antd'
import type { ReactElement, ReactNode } from 'react'
import { Component } from 'react'

interface ErrorBoundaryProps {
  children: ReactNode
}

interface ErrorBoundaryState {
  error: Error | null
}

/**
 * 全局错误边界（Error Boundary）。
 *
 * React 渲染阶段的异常（组件 throw、undefined 解引用、key 缺失等）默认会让整棵
 * 子树白屏卸载且无任何用户可见提示 —— 这正是「报错没显示，bug 藏在里面」的来源。
 *
 * 本组件捕获后代组件渲染期异常，做两件事：
 * 1. 用 antd `<Result status="error">` 渲染兜底 UI，给出「重试」「返回首页」入口，
 *    不再静默白屏；
 * 2. 在 `componentDidCatch` 里把错误与堆栈写入 `console.error`，确保开发态可见、
 *    生产态可被前端监控采集，bug 不会被埋没。
 *
 * 注：Error Boundary 必须是类组件（React 限制），且不可使用 hooks，避免再次抛错。
 */
export class ErrorBoundary extends Component<ErrorBoundaryProps, ErrorBoundaryState> {
  override state: ErrorBoundaryState = { error: null }

  static getDerivedStateFromError(error: Error): ErrorBoundaryState {
    return { error }
  }

  override componentDidCatch(error: Error, info: { componentStack: string }): void {
    // 不吞错：把渲染期异常显式落到控制台，便于定位与上报。
    console.error('[ErrorBoundary] 渲染异常：', error, info.componentStack)
  }

  private readonly handleRetry = (): void => {
    this.setState({ error: null })
  }

  private readonly handleGoHome = (): void => {
    // 用整页跳转，避免依赖可能也处于异常态的路由上下文。
    window.location.assign('/')
  }

  override render(): ReactElement | ReactNode {
    const { error } = this.state
    if (error === null) {
      return this.props.children
    }
    return (
      <Result
        status="error"
        title="页面渲染异常"
        subTitle={`页面在渲染时遇到错误：${error.message || error.name}。可重试或返回首页，问题已记录到控制台。`}
        extra={[
          <Button key="retry" type="primary" onClick={this.handleRetry}>
            重试
          </Button>,
          <Button key="home" onClick={this.handleGoHome}>
            返回首页
          </Button>,
        ]}
      />
    )
  }
}
