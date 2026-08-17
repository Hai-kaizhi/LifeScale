## 变更说明 / What changed

<!-- 简要描述本次改动 -->

## 类型 / Type

- [ ] Bug fix
- [ ] Feature
- [ ] Refactor
- [ ] Docs
- [ ] CI / 部署

## 验证 / Verification

<!-- 请在提交前实际运行并如实填写 -->
- [ ] 后端：`cd backend && mvn test` 通过
- [ ] 中台：`cd admin-web && pnpm lint && pnpm typecheck && pnpm build` 通过
- [ ] 桌面：`cd desktop && pnpm lint && pnpm typecheck` 通过
- [ ] Docker：`docker compose config` 通过 / `docker compose up -d --build` 启动成功
- [ ] 未引入新的敏感信息（环境变量/密钥只进 `.env*`，不写死代码）

## 相关 issue

<!-- 若有，填 #issue 编号 -->
