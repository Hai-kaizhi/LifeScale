# ============================================================
# LifeScale 中台 Web 镜像：多阶段构建 + nginx 静态托管
# 构建参数：
#   VITE_API_BASE_URL  后端 API 基础地址（默认 http://localhost:18080，容器外可访问）
#   VITE_BASE_PATH     SPA 部署子路径（默认 /admin/，需与 nginx.conf 保持一致）
# ============================================================

# ---- 构建阶段 ----
FROM node:20-alpine AS builder
WORKDIR /workspace
RUN corepack enable
COPY package.json pnpm-lock.yaml ./
RUN pnpm install --frozen-lockfile
COPY . .
ARG VITE_API_BASE_URL=http://localhost:18080
ARG VITE_BASE_PATH=/admin/
ENV VITE_API_BASE_URL=$VITE_API_BASE_URL \
    VITE_BASE_PATH=$VITE_BASE_PATH
RUN pnpm build

# ---- 运行阶段 ----
FROM nginx:1.27-alpine
# 默认部署在 /admin/ 子路径：dist 放到 html/admin/ 下，与 nginx.conf 的 location 对应
COPY --from=builder /workspace/dist /usr/share/nginx/html/admin
COPY nginx.conf /etc/nginx/conf.d/default.conf
EXPOSE 8080
