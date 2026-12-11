import CGosslens

/// Pixel layout of a camera frame as delivered by the platform.
/// Raw values mirror the frozen C enum.
public enum GossPixelFormat: UInt32, Sendable {
    case nv12 = 0
    case nv21 = 1
    case i420 = 2
    case bgra8 = 3
    case rgba8 = 4
    /// Raw Bayer mosaics, demosaiced on the CPU by submitFrameRgbaCopy.
    case bayerRggb8 = 5
    case bayerBggr8 = 6
    case bayerGrbg8 = 7
    case bayerGbrg8 = 8
    case bayerRggb16 = 9
    case bayerBggr16 = 10
    case bayerGrbg16 = 11
    case bayerGbrg16 = 12
    /// Single-channel frames: a thermal or near-infrared sensor, or one band of
    /// a multispectral stack. Sixteen bits comes in both byte orders because
    /// thermal sensors ship either.
    case mono8 = 13
    case mono16LittleEndian = 14
    case mono16BigEndian = 15
}

/// How a single-channel frame becomes a picture. Grey is the band itself;
/// ironbow and rainbow are the thermal conventions, where a reader judges by
/// hue rather than lightness.
public enum GossMonoPalette: UInt32, Sendable {
    case grey = 0
    case ironbow = 1
    case rainbow = 2
}

/// How a single-channel frame is read, and what the last one held.
public typealias GossMonoMapping = goss_mono_mapping
public typealias GossMonoReading = goss_mono_reading

public enum GossColorStandard: UInt32, Sendable {
    case bt601 = 0
    case bt709 = 1
    case bt2020 = 2
}

public enum GossColorRange: UInt32, Sendable {
    case video = 0
    case full = 1
}

/// Platform thermal pressure, fed by the SDK from the OS thermal API.
public enum GossThermal: UInt32, Sendable {
    case nominal = 0
    case fair = 1
    case serious = 2
    case critical = 3
}

/// How the pipeline is currently degraded. Levels only trade effect
/// quality; capture and preview never stop.
public enum GossDegradeLevel: UInt32, Sendable {
    case full = 0
    case reducedMlCadence = 1
    case segmentationOff = 2
    case beautySimplified = 3
    case passthrough = 4
}

/// Describes one camera frame. rotationDegrees is the clockwise turn to
/// apply for upright display, a multiple of 90; mirrored flips
/// horizontally, for front cameras.
public struct GossFrameDesc {
    public var width: UInt32
    public var height: UInt32
    public var pixelFormat: GossPixelFormat
    public var colorStandard: GossColorStandard
    public var colorRange: GossColorRange
    public var rotationDegrees: UInt32
    public var mirrored: Bool
    public var timestampUs: Int64

    public init(width: UInt32, height: UInt32, pixelFormat: GossPixelFormat, colorStandard: GossColorStandard = .bt709, colorRange: GossColorRange = .video, rotationDegrees: UInt32 = 0, mirrored: Bool = false, timestampUs: Int64 = 0) {
        self.width = width
        self.height = height
        self.pixelFormat = pixelFormat
        self.colorStandard = colorStandard
        self.colorRange = colorRange
        self.rotationDegrees = rotationDegrees
        self.mirrored = mirrored
        self.timestampUs = timestampUs
    }

    var raw: goss_frame_desc {
        var flags = (rotationDegrees / 90) << GOSS_FRAME_ROTATION_SHIFT
        if mirrored { flags |= GOSS_FRAME_FLAG_MIRROR }
        return goss_frame_desc(
            width: width, height: height,
            pixel_format: pixelFormat.rawValue, color_standard: colorStandard.rawValue, color_range: colorRange.rawValue,
            flags: flags, timestamp_us: timestampUs
        )
    }
}
