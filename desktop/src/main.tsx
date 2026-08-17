import React from "react";
import ReactDOM from "react-dom/client";
import { App } from "./app/App";
import { createAppServices } from "./app/createAppServices";
import { ServicesProvider } from "./app/ServicesContext";
import { AppConfigProvider } from "./shared/antdSetup";
import "./styles/global.css";

const root = document.getElementById("root");

if (root === null) {
  throw new Error("LifeScale root element is missing");
}

const services = createAppServices();

ReactDOM.createRoot(root).render(
  <React.StrictMode>
    <AppConfigProvider>
      <ServicesProvider services={services}>
        <App />
      </ServicesProvider>
    </AppConfigProvider>
  </React.StrictMode>,
);
