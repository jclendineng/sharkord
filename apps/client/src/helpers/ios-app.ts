export const IOS_APP_URL = 'https://apps.apple.com/app/id6839653428';

// an ipad's safari asks for the desktop site and says it is a mac, only its touch screen gives it away
export const isIosDevice =
  /iPhone|iPad|iPod/.test(navigator.userAgent) ||
  (navigator.userAgent.includes('Macintosh') && navigator.maxTouchPoints > 1);

// safari draws its own app banner from the apple-itunes-app tag in index.html, other ios browsers don't
export const isIosSafari =
  isIosDevice && !/CriOS|FxiOS|EdgiOS|OPiOS/.test(navigator.userAgent);
