package com.lifescale.backend.account.controller;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.lifescale.backend.account.dto.req.RegisterRequest;
import com.lifescale.backend.account.dto.req.SendRegisterCodeRequest;
import com.lifescale.backend.account.dto.req.LoginRequest;
import com.lifescale.backend.account.dto.resp.LoginResponse;
import com.lifescale.backend.account.dto.resp.RegisterResponse;
import com.lifescale.backend.account.dto.resp.SendCodeResponse;
import com.lifescale.backend.account.dto.resp.UserinfoResponse;
import com.lifescale.backend.account.service.LoginService;
import com.lifescale.backend.account.service.RefreshService;
import com.lifescale.backend.account.service.RegisterService;
import com.lifescale.backend.account.service.SessionService;
import com.lifescale.backend.common.exception.BusinessException;
import com.lifescale.backend.common.exception.GlobalExceptionHandler;
import com.lifescale.backend.common.response.ResultCode;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.Mock;
import org.mockito.ArgumentCaptor;
import org.mockito.junit.jupiter.MockitoExtension;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;

import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.Mockito.when;
import static org.mockito.Mockito.verify;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

/**
 * 注册接口契约测试（R-130）。
 *
 * 用 standalone MockMvc（不加载 Spring 上下文），避免 @WebMvcTest 牵连 @MapperScan 导致
 * DataSource/SqlSessionFactory 缺失。聚焦 Controller 路径/校验/响应结构/异常映射。
 */
@DisplayName("注册接口 AuthController")
@ExtendWith(MockitoExtension.class)
class AuthControllerTest {

    private MockMvc mockMvc;

    private final ObjectMapper objectMapper = new ObjectMapper();

    @Mock
    private RegisterService registerService;

    @Mock
    private LoginService loginService;

    @Mock
    private RefreshService refreshService;

    @Mock
    private SessionService sessionService;

    @BeforeEach
    void setUp() {
        AuthController controller = new AuthController(registerService, loginService, refreshService, sessionService);
        // standalone 模式：手动绑定 Controller + 全局异常处理，不加载 Spring 上下文
        mockMvc = MockMvcBuilders.standaloneSetup(controller)
                .setControllerAdvice(new GlobalExceptionHandler())
                .build();
    }

    @Test
    @DisplayName("POST /auth/register/send-code 成功返回 200 + {code:0, data.expireIn}")
    void sendRegisterCodeSuccess() throws Exception {
        when(registerService.sendRegisterCode(any(), anyString()))
                .thenReturn(new SendCodeResponse(600L));

        SendRegisterCodeRequest req = new SendRegisterCodeRequest();
        req.setEmail("user@example.com");
        req.setPhone("13812345678");
        req.setPassword("Abcd1234xy");
        req.setBetaCode("VALIDCODE01");

        mockMvc.perform(post("/auth/register/send-code")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(objectMapper.writeValueAsString(req)))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.code").value(0))
                .andExpect(jsonPath("$.data.expireIn").value(600));
    }

    @Test
    @DisplayName("send-code：缺必填字段 → 400 PARAM_FIELD_ERROR")
    void sendRegisterCodeMissingField() throws Exception {
        SendRegisterCodeRequest req = new SendRegisterCodeRequest();
        req.setEmail("user@example.com");
        // 缺 phone/password/betaCode

        mockMvc.perform(post("/auth/register/send-code")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(objectMapper.writeValueAsString(req)))
                .andExpect(status().isBadRequest())
                .andExpect(jsonPath("$.code").value(40002));
    }

    @Test
    @DisplayName("send-code：邮箱格式错 → 400")
    void sendRegisterCodeInvalidEmail() throws Exception {
        SendRegisterCodeRequest req = new SendRegisterCodeRequest();
        req.setEmail("not-an-email");
        req.setPhone("13812345678");
        req.setPassword("Abcd1234xy");
        req.setBetaCode("VALIDCODE01");

        mockMvc.perform(post("/auth/register/send-code")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(objectMapper.writeValueAsString(req)))
                .andExpect(status().isBadRequest());
    }

    @Test
    @DisplayName("send-code：内测码无效 → 409 BETA_CODE_INVALID")
    void sendRegisterCodeBetaCodeInvalid() throws Exception {
        when(registerService.sendRegisterCode(any(), anyString()))
                .thenThrow(new BusinessException(ResultCode.BETA_CODE_INVALID));

        SendRegisterCodeRequest req = new SendRegisterCodeRequest();
        req.setEmail("user@example.com");
        req.setPhone("13812345678");
        req.setPassword("Abcd1234xy");
        req.setBetaCode("BADCODE");

        mockMvc.perform(post("/auth/register/send-code")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(objectMapper.writeValueAsString(req)))
                .andExpect(status().isConflict())
                .andExpect(jsonPath("$.code").value(40902))
                .andExpect(jsonPath("$.message").value("内测码无效或已不可用"));
    }

    @Test
    @DisplayName("POST /auth/register 成功返回 200 + accessToken/refreshToken/user")
    void registerSuccess() throws Exception {
        RegisterResponse resp = RegisterResponse.builder()
                .accessToken("access-token")
                .refreshToken("refresh-token")
                .refreshTokenTtl(2592000L)
                .tokenType("Bearer")
                .user(UserinfoResponse.builder()
                        .userCode("uuid-123")
                        .email("user@example.com")
                        .phone("+8613812345678")
                        .phoneVerified(false)
                        .nickname("LifeScale用户")
                        .status("ACTIVE")
                        .build())
                .build();
        when(registerService.register(any(), anyString())).thenReturn(resp);

        RegisterRequest req = new RegisterRequest();
        req.setEmail("user@example.com");
        req.setPhone("13812345678");
        req.setPassword("Abcd1234xy");
        req.setBetaCode("VALIDCODE01");
        req.setCode("123456");
        req.setPlatform("DESKTOP");

        mockMvc.perform(post("/auth/register")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(objectMapper.writeValueAsString(req)))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.code").value(0))
                .andExpect(jsonPath("$.data.accessToken").value("access-token"))
                .andExpect(jsonPath("$.data.refreshToken").value("refresh-token"))
                .andExpect(jsonPath("$.data.tokenType").value("Bearer"))
                .andExpect(jsonPath("$.data.user.userCode").value("uuid-123"))
                .andExpect(jsonPath("$.data.user.phoneVerified").value(false));
    }

    @Test
    @DisplayName("register：缺验证码 → 400")
    void registerMissingCode() throws Exception {
        RegisterRequest req = new RegisterRequest();
        req.setEmail("user@example.com");
        req.setPhone("13812345678");
        req.setPassword("Abcd1234xy");
        req.setBetaCode("VALIDCODE01");
        // 缺 code

        mockMvc.perform(post("/auth/register")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(objectMapper.writeValueAsString(req)))
                .andExpect(status().isBadRequest());
    }

    @Test
    @DisplayName("register：验证码错误 → 409 VERIFICATION_CODE_INVALID")
    void registerCodeInvalid() throws Exception {
        when(registerService.register(any(), anyString()))
                .thenThrow(new BusinessException(ResultCode.VERIFICATION_CODE_INVALID));

        RegisterRequest req = new RegisterRequest();
        req.setEmail("user@example.com");
        req.setPhone("13812345678");
        req.setPassword("Abcd1234xy");
        req.setBetaCode("VALIDCODE01");
        req.setCode("000000");

        mockMvc.perform(post("/auth/register")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(objectMapper.writeValueAsString(req)))
                .andExpect(status().isConflict())
                .andExpect(jsonPath("$.code").value(40903));
    }

    @Test
    @DisplayName("register：邮箱已注册 → 409 EMAIL_ALREADY_REGISTERED")
    void registerEmailAlreadyRegistered() throws Exception {
        when(registerService.register(any(), anyString()))
                .thenThrow(new BusinessException(ResultCode.EMAIL_ALREADY_REGISTERED));

        RegisterRequest req = new RegisterRequest();
        req.setEmail("user@example.com");
        req.setPhone("13812345678");
        req.setPassword("Abcd1234xy");
        req.setBetaCode("VALIDCODE01");
        req.setCode("123456");

        mockMvc.perform(post("/auth/register")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(objectMapper.writeValueAsString(req)))
                .andExpect(status().isConflict())
                .andExpect(jsonPath("$.code").value(40901))
                .andExpect(jsonPath("$.message").value("该邮箱已注册"));
    }

    @Test
    @DisplayName("POST /auth/login 接受新 identifier 字段")
    void loginAcceptsIdentifier() throws Exception {
        when(loginService.login(any(), anyString())).thenReturn(loginResponse());

        mockMvc.perform(post("/auth/login")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"identifier\":\"13812345678\",\"password\":\"Abcd1234xy\",\"platform\":\"ANDROID\"}"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.data.accessToken").value("access-token"));

        ArgumentCaptor<LoginRequest> captor = ArgumentCaptor.forClass(LoginRequest.class);
        verify(loginService).login(captor.capture(), anyString());
        org.junit.jupiter.api.Assertions.assertEquals("13812345678", captor.getValue().getIdentifier());
    }

    @Test
    @DisplayName("POST /auth/login 兼容旧 email 字段")
    void loginAcceptsLegacyEmailAlias() throws Exception {
        when(loginService.login(any(), anyString())).thenReturn(loginResponse());

        mockMvc.perform(post("/auth/login")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"email\":\"user@example.com\",\"password\":\"Abcd1234xy\",\"platform\":\"DESKTOP\"}"))
                .andExpect(status().isOk());

        ArgumentCaptor<LoginRequest> captor = ArgumentCaptor.forClass(LoginRequest.class);
        verify(loginService).login(captor.capture(), anyString());
        org.junit.jupiter.api.Assertions.assertEquals("user@example.com", captor.getValue().getIdentifier());
    }

    private LoginResponse loginResponse() {
        return LoginResponse.builder()
                .accessToken("access-token")
                .refreshToken("refresh-token")
                .refreshTokenTtl(2592000L)
                .tokenType("Bearer")
                .user(UserinfoResponse.builder()
                        .userCode("uuid-login")
                        .email("user@example.com")
                        .phone("+8613812345678")
                        .phoneVerified(false)
                        .nickname("LifeScale用户")
                        .status("ACTIVE")
                        .build())
                .build();
    }
}
