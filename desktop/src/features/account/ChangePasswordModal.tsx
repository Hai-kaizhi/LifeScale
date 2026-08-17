import {
  App as AntdApp,
  Button as AntdButton,
  Form,
  Input,
  Modal,
} from "antd";
import { useState } from "react";
import type { AccountPort } from "../../domain/ports";
import { mapChangePasswordErrorMessage } from "./accountMessages";
import { clearSession, getAccessToken } from "./sessionStore";

interface ChangeValues {
  oldPassword: string;
  newPassword: string;
  confirmNewPassword: string;
}

interface ChangePasswordModalProps {
  open: boolean;
  onClose: () => void;
  accountPort?: AccountPort | undefined;
}

/**
 * 修改密码弹窗（R-136 校验原密码）。
 *
 * 已登录用户校验原密码后设置新密码；新密码不能与当前相同；
 * 成功后撤销除当前设备外全部会话（后端处理），本地保留当前登录态。
 */
export function ChangePasswordModal({
  open,
  onClose,
  accountPort,
}: ChangePasswordModalProps): JSX.Element {
  const { message } = AntdApp.useApp();
  const [form] = Form.useForm<ChangeValues>();
  const [submitting, setSubmitting] = useState(false);

  function close(): void {
    form.resetFields();
    onClose();
  }

  async function handleChange(): Promise<void> {
    if (!accountPort) {
      message.warning("账号服务未接入");
      return;
    }
    const accessToken = getAccessToken();
    if (!accessToken) {
      message.warning("请先登录后再修改密码");
      close();
      return;
    }
    const values = await form.validateFields();
    setSubmitting(true);
    const result = await accountPort.changePassword(accessToken, {
      oldPassword: values.oldPassword,
      newPassword: values.newPassword,
    });
    setSubmitting(false);
    if (!result.ok) {
      // 令牌过期：清除登录态并引导重新登录
      if (result.error.code === 40101) {
        clearSession();
      }
      message.error(
        mapChangePasswordErrorMessage(result.error.code, result.error.message),
      );
      return;
    }
    message.success("密码修改成功，其他设备需重新登录");
    close();
  }

  return (
    <Modal
      cancelButtonProps={{ style: { display: "none" } }}
      footer={null}
      onCancel={close}
      open={open}
      title="修改密码"
      width={460}
      destroyOnHidden
    >
      <Form<ChangeValues>
        form={form}
        layout="vertical"
        onFinish={() => {
          void handleChange();
        }}
        preserve={false}
      >
        <Form.Item
          label="原密码"
          name="oldPassword"
          rules={[{ required: true, message: "请输入原密码" }]}
        >
          <Input.Password maxLength={20} placeholder="请输入当前密码" />
        </Form.Item>
        <Form.Item
          label="新密码"
          name="newPassword"
          rules={[
            { required: true, message: "请输入新密码" },
            {
              validator: (_, value: string) =>
                value &&
                value.length >= 8 &&
                value.length <= 20 &&
                /[A-Za-z]/.test(value) &&
                /\d/.test(value)
                  ? Promise.resolve()
                  : Promise.reject(
                      new Error("密码需 8-20 字符且含字母和数字"),
                    ),
            },
          ]}
        >
          <Input.Password maxLength={20} placeholder="8-20 字符，含字母和数字" />
        </Form.Item>
        <Form.Item
          label="确认新密码"
          name="confirmNewPassword"
          dependencies={["newPassword"]}
          rules={[
            { required: true, message: "请再次输入新密码" },
            ({ getFieldValue }) => ({
              validator: (_, value: string) =>
                !value || getFieldValue("newPassword") === value
                  ? Promise.resolve()
                  : Promise.reject(new Error("两次输入的新密码不一致")),
            }),
          ]}
        >
          <Input.Password maxLength={20} placeholder="再次输入新密码" />
        </Form.Item>
        <Form.Item style={{ marginBottom: 0 }}>
          <AntdButton
            block
            htmlType="submit"
            loading={submitting}
            type="primary"
          >
            修改密码
          </AntdButton>
        </Form.Item>
      </Form>
    </Modal>
  );
}
