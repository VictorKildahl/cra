// Chromium's call PiP APIs used by the local browser fixtures.
interface MediaSession {
    setActionHandler(action: "enterpictureinpicture", handler: MediaSessionActionHandler | null): void;
}

interface DocumentPictureInPicture {
    readonly window: Window | null;
    requestWindow(options?: { width?: number; height?: number }): Promise<Window>;
}

interface Window {
    readonly documentPictureInPicture: DocumentPictureInPicture;
}
