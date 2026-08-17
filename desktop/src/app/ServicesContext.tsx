import {
  createContext,
  useContext,
  type PropsWithChildren,
} from "react";
import type { AppServices } from "../domain/ports";

const ServicesContext = createContext<AppServices | null>(null);

interface ServicesProviderProps extends PropsWithChildren {
  services: AppServices;
}

export function ServicesProvider({
  children,
  services,
}: ServicesProviderProps): JSX.Element {
  return (
    <ServicesContext.Provider value={services}>
      {children}
    </ServicesContext.Provider>
  );
}

export function useServices(): AppServices {
  const services = useContext(ServicesContext);
  if (services === null) {
    throw new Error("ServicesProvider is required");
  }
  return services;
}
