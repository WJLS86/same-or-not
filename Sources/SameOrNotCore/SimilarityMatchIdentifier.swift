import Foundation

enum SimilarityMatchIdentifier {
    static func image(
        files: [ScannedFile],
        signatures: [String: ImageSignature]
    ) -> String {
        let components = files.compactMap { file in
            signatures[file.id].map(imageSignatureComponent)
        }
        return StableIdentifier.make(prefix: "ignored-image-v1", components: components)
    }

    static func video(
        files: [ScannedFile],
        signatures: [String: VideoSignature]
    ) -> String {
        let components = files.compactMap { file in
            signatures[file.id].map(videoSignatureComponent)
        }
        return StableIdentifier.make(prefix: "ignored-video-v1", components: components)
    }

    static func folder(normalizedName: String, members: [SimilarFolderMember]) -> String {
        StableIdentifier.make(
            prefix: "ignored-folder-v1-\(normalizedName)",
            components: members.map(\.fileSystemIdentifier)
        )
    }

    private static func imageSignatureComponent(_ signature: ImageSignature) -> String {
        [
            "v:\(signature.version)",
            "a:\(hex(signature.averageRotationHashes))",
            "d:\(hex(signature.differenceRotationHashes))",
            "p:\(hex(signature.perceptualRotationHashes))",
            "c:\(Data(signature.colorHistogram).base64EncodedString())",
            "l:\(quantized(signature.lumaStandardDeviation))",
            "r:\(quantized(signature.aspectRatio))"
        ].joined(separator: "|")
    }

    private static func videoSignatureComponent(_ signature: VideoSignature) -> String {
        let frames = signature.frames
            .sorted { $0.sampleIndex < $1.sampleIndex }
            .map {
                "\($0.sampleIndex):\(quantized($0.sampleFraction)):\(imageSignatureComponent($0.signature))"
            }
            .joined(separator: ";")
        return "v:\(signature.version)|d:\(quantized(signature.duration))|r:\(quantized(signature.aspectRatio))|f:\(frames)"
    }

    private static func hex(_ values: [UInt64]) -> String {
        values.map { String(format: "%016llx", $0) }.joined(separator: ",")
    }

    private static func quantized(_ value: Double) -> Int64 {
        Int64((value * 1_000_000).rounded())
    }
}
