import Foundation

struct Sysctl {
    static func run(_ keys: [Int32]) -> String? {
        return data(keys)?.withUnsafeBufferPointer { dataPointer -> String? in
            dataPointer.baseAddress.flatMap { String(validatingUTF8: $0) }
        }
    }

    private static func data(_ keys: [Int32]) -> [Int8]? {
        return keys.withUnsafeBufferPointer { keysPointer in
            var requiredSize = 0
            let preFlightResult = Darwin.sysctl(UnsafeMutablePointer<Int32>(mutating: keysPointer.baseAddress), UInt32(keys.count), nil, &requiredSize, nil, 0)
            guard preFlightResult == 0 else { return nil }
            var data = Array<Int8>(repeating: 0, count: requiredSize)
            let result = data.withUnsafeMutableBufferPointer { dataBuffer -> Int32 in
                return Darwin.sysctl(UnsafeMutablePointer<Int32>(mutating: keysPointer.baseAddress), UInt32(keys.count), dataBuffer.baseAddress, &requiredSize, nil, 0)
            }
            guard result == 0 else { return nil }
            return data
        }
    }
}
