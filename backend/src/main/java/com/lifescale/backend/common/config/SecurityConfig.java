package com.lifescale.backend.common.config;

import com.lifescale.backend.common.security.JwtAuthFilter;
import com.lifescale.backend.common.security.RestAccessDeniedHandler;
import com.lifescale.backend.common.security.RestAuthenticationEntryPoint;
import lombok.RequiredArgsConstructor;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.security.config.Customizer;
import org.springframework.security.config.annotation.web.builders.HttpSecurity;
import org.springframework.security.config.http.SessionCreationPolicy;
import org.springframework.security.crypto.bcrypt.BCryptPasswordEncoder;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.security.web.SecurityFilterChain;
import org.springframework.security.web.authentication.UsernamePasswordAuthenticationFilter;
import org.springframework.web.cors.CorsConfiguration;
import org.springframework.web.cors.CorsConfigurationSource;
import org.springframework.web.cors.UrlBasedCorsConfigurationSource;

import java.util.List;

/**
 * Spring Security 配置（v0.3.1 用户 JWT + v0.3.2 管理员 JWT + CORS）。
 *
 * 规范落地：
 * - 注册 BCrypt 密码编码器（work factor 10，java-springboot 规范 §4.1）；
 * - 无状态会话（账号体系基于 JWT，不创建 HTTP Session）；
 * - CORS：集成 CorsConfigurationSource，让 Security 过滤链在鉴权前处理 OPTIONS 预检
 *   （WebConfig 的 MVC CORS 不经过 Security 过滤链，预检会被 401 拦截）；
 * - 公开路径 permitAll；中台管理 `/admin/**` 需 ROLE_ADMIN；用户端 `/users/me/**` 需 ROLE_USER；
 * - 接入 {@link JwtAuthFilter}（识别用户与管理员两类令牌）；
 * - 鉴权失败 401 由 {@link RestAuthenticationEntryPoint}，角色不符 403 由 {@link RestAccessDeniedHandler}。
 */
@Configuration
@RequiredArgsConstructor
public class SecurityConfig {

    private final JwtAuthFilter jwtAuthFilter;
    private final RestAuthenticationEntryPoint authenticationEntryPoint;
    private final RestAccessDeniedHandler accessDeniedHandler;

    /**
     * 密码编码器：BCrypt，work factor ≥ 10（RINF207-1）。
     */
    @Bean
    public PasswordEncoder passwordEncoder() {
        return new BCryptPasswordEncoder(10);
    }

    /**
     * CORS 配置源（v0.3.2）：供 Security 过滤链使用，处理跨域预检。
     *
     * 开发环境放行所有来源（生产由 Nginx 网关管控跨域与 TLS 终结，devops 规范 §3）。
     * 关键：Spring Security 的 CORS 处理在鉴权之前，确保 OPTIONS 预检不被 401 拦截。
     */
    @Bean
    public CorsConfigurationSource corsConfigurationSource() {
        CorsConfiguration config = new CorsConfiguration();
        config.setAllowedOriginPatterns(List.of("*"));
        config.setAllowedMethods(List.of("GET", "POST", "PUT", "PATCH", "DELETE", "OPTIONS"));
        config.setAllowedHeaders(List.of("*"));
        config.setAllowCredentials(true);
        config.setMaxAge(3600L);
        // 暴露自定义头（如有）
        config.setExposedHeaders(List.of("Authorization"));

        UrlBasedCorsConfigurationSource source = new UrlBasedCorsConfigurationSource();
        source.registerCorsConfiguration("/**", config);
        return source;
    }

    @Bean
    public SecurityFilterChain securityFilterChain(HttpSecurity http) throws Exception {
        http
                .csrf(csrf -> csrf.disable())
                .cors(Customizer.withDefaults())
                .sessionManagement(sm -> sm.sessionCreationPolicy(SessionCreationPolicy.STATELESS))
                .authorizeHttpRequests(auth -> auth
                        // 公开路径：健康检查、接口文档
                        .requestMatchers(
                                "/actuator/**",
                                "/doc.html",
                                "/swagger-ui/**",
                                "/v3/api-docs/**",
                                "/webjars/**",
                                "/favicon.ico",
                                "/api/ping"
                        ).permitAll()
                        // 公开路径：用户注册/登录/刷新/密码重置（R-130/R-132/R-133/R-135）
                        .requestMatchers(
                                "/auth/register/**",
                                "/auth/register",
                                "/auth/login",
                                "/auth/refresh",
                                "/auth/password/reset/**",
                                "/auth/password/reset"
                        ).permitAll()
                        // 公开路径：中台管理员登录
                        .requestMatchers(
                                "/admin/auth/login"
                        ).permitAll()
                        // 中台管理接口：需管理员角色（R-141/R-142/R-143）
                        .requestMatchers("/admin/**").hasRole("ADMIN")
                        // 用户端受保护接口：需用户角色（R-134/R-136/R-137/R-138/R-139）
                        .requestMatchers("/users/me/**", "/auth/logout", "/auth/password/change").hasRole("USER")
                        // 云同步接口：需用户角色（R-INF-209 / R-144）
                        .requestMatchers("/sync/**").hasRole("USER")
                        // 其余需登录
                        .anyRequest().authenticated()
                )
                .exceptionHandling(eh -> eh
                        .authenticationEntryPoint(authenticationEntryPoint)
                        .accessDeniedHandler(accessDeniedHandler))
                .formLogin(form -> form.disable())
                .httpBasic(basic -> basic.disable())
                .addFilterBefore(jwtAuthFilter, UsernamePasswordAuthenticationFilter.class);
        return http.build();
    }
}
