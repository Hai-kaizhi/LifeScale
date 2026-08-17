package com.lifescale.backend;

import org.mybatis.spring.annotation.MapperScan;
import org.springframework.boot.SpringApplication;
import org.springframework.boot.autoconfigure.SpringBootApplication;
import org.springframework.scheduling.annotation.EnableAsync;
import org.springframework.scheduling.annotation.EnableScheduling;

/**
 * LifeScale 服务端启动类。
 *
 * 工程结构：模块化单体，按业务域包分模块（common / account / admin / audit），
 * 每域内 Controller / Service / DAO 分层（java-springboot 规范 §1）。
 */
@SpringBootApplication
@EnableAsync
@EnableScheduling
@MapperScan("com.lifescale.backend.**.mapper")
public class BackendApplication {

    public static void main(String[] args) {
        SpringApplication.run(BackendApplication.class, args);
    }
}
