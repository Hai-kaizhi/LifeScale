import "@testing-library/jest-dom/vitest";

class ResizeObserverStub {
  observe(): void {}
  unobserve(): void {}
  disconnect(): void {}
}

globalThis.ResizeObserver = ResizeObserverStub;

const globalWithPointerEvent = globalThis as unknown as {
  PointerEvent?: typeof PointerEvent;
};
if (globalWithPointerEvent.PointerEvent === undefined) {
  class PointerEventStub extends MouseEvent {
    readonly pointerId: number;

    constructor(type: string, init: PointerEventInit = {}) {
      super(type, init);
      this.pointerId = init.pointerId ?? 0;
    }
  }
  globalWithPointerEvent.PointerEvent =
    PointerEventStub as unknown as typeof PointerEvent;
}

const documentPrototype = Document.prototype as unknown as {
  getAnimations?: () => Animation[];
};
if (documentPrototype.getAnimations === undefined) {
  documentPrototype.getAnimations = () => [];
}
const elementPrototype = Element.prototype as unknown as {
  getAnimations?: () => Animation[];
};
if (elementPrototype.getAnimations === undefined) {
  elementPrototype.getAnimations = () => [];
}

const htmlElementPrototype = HTMLElement.prototype as unknown as {
  releasePointerCapture?: (pointerId: number) => void;
  setPointerCapture?: (pointerId: number) => void;
};
if (htmlElementPrototype.setPointerCapture === undefined) {
  htmlElementPrototype.setPointerCapture = () => undefined;
}
if (htmlElementPrototype.releasePointerCapture === undefined) {
  htmlElementPrototype.releasePointerCapture = () => undefined;
}

// antd v6 reads matchMedia for responsive popup placement; jsdom does not
// implement it at runtime, so provide a minimal stub.
const windowWithMatchMedia = window as unknown as {
  matchMedia?: (query: string) => MediaQueryList;
};
if (windowWithMatchMedia.matchMedia === undefined) {
  windowWithMatchMedia.matchMedia = (query: string): MediaQueryList => ({
    matches: false,
    media: query,
    onchange: null,
    addListener: () => undefined,
    removeListener: () => undefined,
    addEventListener: () => undefined,
    removeEventListener: () => undefined,
    dispatchEvent: () => false,
  });
}
