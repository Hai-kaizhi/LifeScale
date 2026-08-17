/// <reference types="vite/client" />

/**
 * CSS Modules 类型声明（v0.4.1 修复 noUncheckedIndexedAccess 下的 className 报错）。
 *
 * vite/client 默认把 *.module.css 声明为 `{ readonly [key: string]: string }`，
 * 在 `noUncheckedIndexedAccess: true` 下索引访问返回 `string | undefined`，
 * 导致 `className={styles.xxx}` 在 exactOptionalPropertyTypes 下报错。
 *
 * 这里显式声明为 `Record<string, string>` 的精确映射，让属性访问返回 string。
 */
declare module "*.module.css" {
  const classes: Record<string, string>;
  export default classes;
}
