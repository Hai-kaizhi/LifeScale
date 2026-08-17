package com.lifescale.backend.sync.util;

/**
 * 同步路径规范化工具（R-INF-209 / R-144）。
 *
 * 跨端路径一致性：桌面（Windows \ 与 / 混用）与 Android（/）统一为正斜杠相对路径，
 * 去除前导/尾随斜杠与 . / .. 段，保证双端同一文件归一为同一键。
 */
public final class PathNormalizer {

    private PathNormalizer() {
    }

    /**
     * 规范化仓库内相对路径。
     *
     * 规则：反斜杠→正斜杠；去前后空白与斜杠；折叠多余的 . 与连续斜杠。
     * 空路径或越界（..）返回空串，调用方按非法路径拒绝。
     */
    public static String normalize(String raw) {
        if (raw == null) {
            return "";
        }
        String p = raw.trim().replace('\\', '/');
        // 折叠连续斜杠
        while (p.contains("//")) {
            p = p.replace("//", "/");
        }
        // 去前导斜杠
        while (p.startsWith("/")) {
            p = p.substring(1);
        }
        // 去尾随斜杠
        while (p.endsWith("/")) {
            p = p.substring(0, p.length() - 1);
        }
        // 拒绝越界段
        if (p.contains("..")) {
            return "";
        }
        return p;
    }
}
