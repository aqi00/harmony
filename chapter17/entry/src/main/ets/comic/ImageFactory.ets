import { image } from '@kit.ImageKit';
import { TiffDecoder, TiffImage } from './Tiff';

/** 页面图片解码：TIFF 走自研 G4 解码，其余交回系统图像框架 */
export class ImageFactory {
  static isTiff(data: Uint8Array): boolean {
    if (data.length < 4) {
      return false;
    }
    if (data[0] === 0x49 && data[1] === 0x49 && data[2] === 0x2A && data[3] === 0x00) {
      return true;
    }
    if (data[0] === 0x4D && data[1] === 0x4D && data[2] === 0x00 && data[3] === 0x2A) {
      return true;
    }
    return false;
  }

  static async decode(data: Uint8Array): Promise<image.PixelMap> {
    if (ImageFactory.isTiff(data)) {
      const tif: TiffImage = TiffDecoder.decode(data);
      const options: image.InitializationOptions = {
        size: { width: tif.width, height: tif.height },
        srcPixelFormat: image.PixelMapFormat.RGBA_8888,
        pixelFormat: image.PixelMapFormat.RGBA_8888
      };
      return await image.createPixelMap(tif.rgba.buffer as ArrayBuffer, options);
    }
    const source: image.ImageSource = image.createImageSource(data.buffer as ArrayBuffer);
    const pixelMap = await source.createPixelMap();
    source.release();
    return pixelMap;
  }
}
