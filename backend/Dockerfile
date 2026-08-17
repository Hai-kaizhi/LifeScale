# LifeScale 服务端镜像（多阶段构建）
# 构建：docker build -t lifescale-backend .
# 运行：配置通过环境变量注入，禁止入镜像（12-factor）
# 说明：仓库未携带 Maven Wrapper，构建阶段直接用官方 maven 镜像编译。

# ===== 构建阶段 =====
FROM maven:3.9-eclipse-temurin-21 AS builder
WORKDIR /workspace
# 依赖先 copy pom 再 copy 源码，利用层缓存
COPY pom.xml .
RUN mvn -B -f pom.xml dependency:go-offline || true
COPY src ./src
# 构建（跳过测试，CI 单独跑测试）
RUN --mount=type=cache,target=/root/.m2 mvn -B -f pom.xml clean package -DskipTests

# ===== 运行阶段 =====
FROM eclipse-temurin:21-jre-alpine
WORKDIR /app

# 非 root 用户运行
RUN addgroup -S lifescale && adduser -S lifescale -G lifescale

COPY --from=builder /workspace/target/lifescale-backend-*.jar /app/app.jar

RUN chown -R lifescale:lifescale /app
USER lifescale

EXPOSE 18080

ENV JAVA_OPTS="-XX:+UseG1GC -XX:MaxRAMPercentage=75.0 -Dfile.encoding=UTF-8"
ENV SPRING_PROFILES_ACTIVE=prod

ENTRYPOINT ["sh", "-c", "java $JAVA_OPTS -jar /app/app.jar"]
