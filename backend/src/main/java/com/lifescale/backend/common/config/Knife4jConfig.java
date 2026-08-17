package com.lifescale.backend.common.config;

import io.swagger.v3.oas.models.OpenAPI;
import io.swagger.v3.oas.models.info.Contact;
import io.swagger.v3.oas.models.info.Info;
import io.swagger.v3.oas.models.info.License;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;

/**
 * Knife4j / OpenAPI 接口文档配置。
 *
 * 访问路径：{@code /doc.html}。
 */
@Configuration
public class Knife4jConfig {

    @Bean
    public OpenAPI lifescaleOpenApi() {
        return new OpenAPI()
                .info(new Info()
                        .title("LifeScale 服务端 API")
                        .description("LifeScale 账号 / 中台 / 审计 / 同步服务端接口文档")
                        .version("v0.3.0")
                        .contact(new Contact().name("LifeScale 工程组"))
                        .license(new License().name("Proprietary")));
    }
}
