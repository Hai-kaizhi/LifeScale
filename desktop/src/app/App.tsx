import { HashRouter, Navigate, Route, Routes, useLocation } from "react-router-dom";
import { StartupPage } from "../pages/StartupPage";
import { VaultSetupPage } from "../pages/VaultSetupPage";
import { WorkbenchPage } from "../pages/WorkbenchPage";

export function App(): JSX.Element {
  return (
    <HashRouter
      future={{ v7_relativeSplatPath: true, v7_startTransition: true }}
    >
      <Routes>
        <Route element={<StartupPage />} path="/" />
        <Route element={<VaultSetupPage />} path="/setup" />
        <Route element={<WorkbenchPage view="today" />} path="/today" />
        <Route element={<WorkbenchPage view="knowledge" />} path="/knowledge" />
        <Route element={<WorkbenchPage view="document" />} path="/document" />
        {/* v0.6 兼容：旧「计划」「历史」入口重定向到今日页日历模式。 */}
        <Route element={<PlanRedirect />} path="/plan" />
        <Route element={<PlanRedirect />} path="/period" />
        <Route element={<DayRedirect />} path="/period/day" />
        <Route element={<HistoryRedirect />} path="/history" />
        <Route element={<HistoryRedirect />} path="/calendar" />
        <Route element={<Navigate replace to="/today" />} path="/review" />
        <Route element={<LegacyRedirect target="/document" />} path="/history/report" />
        <Route element={<LegacyRedirect target="/document" />} path="/period/report" />
        <Route element={<LegacyRedirect target="/document" />} path="/calendar/report" />
        <Route element={<Navigate replace to="/" />} path="*" />
      </Routes>
    </HashRouter>
  );
}

function LegacyRedirect({ target }: { target: string }): JSX.Element {
  const location = useLocation();
  return <Navigate replace to={`${target}${location.search}`} />;
}

function PlanRedirect(): JSX.Element {
  const location = useLocation();
  const query = new URLSearchParams(location.search);
  const kind = query.get("kind");
  const date = query.get("date");
  const target = new URLSearchParams();
  target.set(
    "mode",
    kind === "day" || kind === "month" || kind === "year" || kind === "week"
      ? kind
      : "week",
  );
  if (date !== null) target.set("date", date);
  return <Navigate replace to={`/today?${target.toString()}`} />;
}

function DayRedirect(): JSX.Element {
  const location = useLocation();
  const query = new URLSearchParams(location.search);
  const date = query.get("date");
  const target = new URLSearchParams({ mode: "day" });
  if (date !== null) target.set("date", date);
  return <Navigate replace to={`/today?${target.toString()}`} />;
}

function HistoryRedirect(): JSX.Element {
  const location = useLocation();
  const query = new URLSearchParams(location.search);
  const mode = query.get("mode");
  const date = query.get("date");
  const edit = query.get("edit");
  const target = new URLSearchParams();
  // 默认粒度与今日页「日历」入口一致（week），避免别名进入后初始档位不同。
  target.set(
    "mode",
    mode === "day" || mode === "week" || mode === "month" ? mode : "week",
  );
  if (date !== null) target.set("date", date);
  if (edit === "1") target.set("edit", "1");
  return <Navigate replace to={`/today?${target.toString()}`} />;
}
