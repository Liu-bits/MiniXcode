import XCTest
import Foundation
@testable import MiniXcode

/// 内嵌 XZ 夹具由 Python lzma / xz CLI 预生成（2026-12）：
/// - small：1520 字节文本，分别覆盖 none / CRC32 / CRC64 / SHA-256 Check
/// - multiBlock：5000 字节图案，xz --block-size=4096 生成 2 个 Block
/// - lcg：400 字节高熵数据，触发 LZMA2 未压缩块
/// - cpioXZ：与 XcodeArchiveExtractionTests 的合成 XIP 相同 7 条 odc cpio
///   （big.bin 8000 字节），用于 pbzx 'x' 真实 XZ 解码路径
/// - aeaXZ：与 makeSyntheticAAPayload(bigFileSize: 8000) 相同的 10743 字节
///   AA01 载荷，用于 AEA 'x' segment 的 XZ 解码路径
enum XZTestFixtures {
    static let aeaPayloadLength = 10_743
    static let cpioLength = 10_555

    static let smallNoneBase64 =
        "/Td6WFoAAAD/EtlBAgAhAQgAAADYDyMT4AXvADZdACaaScawCx0xvq5qlMI9GCzG2PugzvsVKJtQXmGzkmWQA3jaanMMiUttkia4FLxYgakUJoXmAAAAAAABSvALAAAAiyqj8qgACvwCAAAAAABZWg=="
    static let smallCRC32Base64 =
        "/Td6WFoAAAFpIt42AgAhAQgAAADYDyMT4AXvADZdACaaScawCx0xvq5qlMI9GCzG2PugzvsVKJtQXmGzkmWQA3jaanMMiUttkia4FLxYgakUJoXmAAAAADx4E8AAAU7wCwAAAJ1oMmk+MA2LAgAAAAABWVo="
    static let smallCRC64Base64 =
        "/Td6WFoAAATm1rRGAgAhAQgAAADYDyMT4AXvADZdACaaScawCx0xvq5qlMI9GCzG2PugzvsVKJtQXmGzkmWQA3jaanMMiUttkia4FLxYgakUJoXmAAAAAFbgQIlhCQd2AAFS8AsAAAB9qiYdscRn+wIAAAAABFla"
    static let smallSHA256Base64 =
        "/Td6WFoAAArh+wyhAgAhAQgAAADYDyMT4AXvADZdACaaScawCx0xvq5qlMI9GCzG2PugzvsVKJtQXmGzkmWQA3jaanMMiUttkia4FLxYgakUJoXmAAAAAM5RpzitzRZThCzFbugQFy5Je000D7B5NvIjbzoS/ZwzAAFq8AsAAAC9Lw/1tunfHAIAAAAAClla"

    static let multiBlockBase64 =
        "/Td6WFoAAAFpIt42AgAhARYAAAB0L+Wj4A//AQldAAWM7AHjJaU6DS/tF4KdAHhKknpocMKOGRK9ESvwJywPNb5EFwaJ8tppKjWR9jZutNwrzeKWKC8zu31JPpGtA9UhLRAZJmPu88meOB1NhuTqkAjzYM6f9bccvUj3ZvB/3EjjlP1gCYxYSA3xK6pNuJb00knDhIfGhf8hRrT1Pt4mRjvlzDDvmu9NOP1IIk22rzVTOwt9kWXnu3OrA/COgd9HQ5xgHCGUUGeG24jIJVEnU6MFqIfNqEXv//wsxn93o3JsK45z9hOythW5S9EQak1RojRBECFIovm5xGBRQSzPkDPWCKvlLvkJN98jnEQ/g7Wi6USlEKHWdS3LEU47lblx+/VRrB8L9TQAAAAABLJ7/QIAIQEWAAAAdC/lo+ADhwD5XQAFjOwB4yWlOg0v7ReCnQB4SpJ6aHDCjhkSvREr8CcsDzW+RBcGifLaaSo1kfY2brTcK83iligvM7t9ST6RrQPVIS0QGSZj7vPJnjgdTYbk6pAI82DOn/W3HL1I92bwf9xI45T9YAmMWEgN8SuqTbiW9NJJw4SHxoX/IUa09T7eJkY75cww75rvTTj9SCJNtq81UzsLfZFl57tzqwPwjoHfR0OcYBwhlFBnhtuIyCVRJ1OjBaiHzahF7//8LMZ/d6NybCuOc/YTsrYVuUvREGpNUaI0QRAhSKL5ucRgUUEsz5Az1gir5S75CTffI5xEP4O1oulEhaL8wAAAAAAAB/jZKwACoQKAIJECiAcAAFaUC1ab41FAAwAAAAABWVo="

    static let lcgBase64 =
        "/Td6WFoAAAD/EtlBAgAhAQgAAADYDyMTAQGPNuCGV4tfSYhlIG1IVEqxRfr3ituMiXGds2Rm80kAPVaVdn/0DekCt8RpgfEDP8lDs8ZXZ5klcP2Xow2JW2wwODrpdh4sIvMCEKyz7sMyeRKik3y6ghdSU0lRQtCWl6TxOy8bIWqbvQbho4Dxagd+x4X34REUtJJNTAf7rlxocOh+AQ6tX+s1AyRH2JVkJkya709iDi9V3j13oaLuo0cgpsDe6NS2rGXcGtgdVLF5BuhGuc+1yFcZGfVBEz3zIvTckgcyDit+iRpY2CaP5XGIMsMb7XDnGVp7RkygLmxr4FtXg2o1lAIS58gPQIsnAWAcdhx0DKoB66A9ag83vhiLG0gcA4vV4KQUp4gqcDKgz3BAKBC7QHdNawCKmLMvoVM2cF9ksOrBGhWGkhdKWErLGddvYxLv6DJgDNvq35kERuqwn+au4VV/AkrArgp6fv4qxeUBCg/DgKou0yXfacMonL3y2O/dTRWVLOkLgxFBxtdqQ3EADX5TF4sr4Lei43LSHTF+QhVhUS+6J71tKBk1eAAAAaADkAMAAB7g7yKoAAr8AgAAAAAAWVo="

    static let cpioXZBase64 =
        "/Td6WFoAAAFpIt42AgAhAQgAAADYDyMT4Ck6AspdABgN3wegMcgDNW+FvOIg9kqsvyx8YnqlqdkDtGp5ZOmd0fzrlOmLQ3h4DDTekKKbzR4CP/2brOlYwltT19Jx3TCjmB10IswMZZtUZ4A1QG6Fb/2vjLrDKMJvjGikVsIi3bw/TBNy3Sp2D+TpZrgfcbdom5eYNhEP3keIQWELXFeJsqlMmrqZu9xIrjLQxf+dHQLzFFmbd+RQurUUdIzLqZIoUXcD2JmYbeU0FEYiCzSGsCP/cJUHpVtvX02QvXYtNJe8hksD2iiTCOR4GlsDA7Dj4/fH6/wEVOvtUCV92Hps4Oie+0TitHWXoMmcFB6PtKnD3bVQ1EP5OUCluB5z6zw4pJP4R5Ibs9Rr1GT29vMu8bIzZewsCm7U1utouuaGAsOfAy5MsHvJKRkGG7njeVvJv6R0K0IG0Z1HgfEVUuG1y+sQB8JKFdCdmJMfn4rfN0PnMnRB49sbs3tWBMpt8nNAn1rXO1a65SUKriCaSwOUlHvUxlLqPHdzIoDjbziIooIR7Sj/rAeOBBXYIKQmv2pTDQcjASZnAeptRXs7CIuLTnA8U0HTIIdpShChvbW5HijnrjYs9P5A6hr17/Ya3Q8dmX/uckFQK4SSCbj1kN/LMRss2x3DMcBUpRriNuWF6a7FQ1wa4vxBBkCNIrssQOY1kvTEjN7MpPuIBy2b8/m4BsHGZ1by0mNEQ2on0/qhE0mFub7WHGsFzXJAEPzsr5yyRMPN1GRDo++vTj1sg5MlaZxjiMLsFuj9/ErNFI1KB3Hpef2/Fy8K5G1gau+JsuE1zOzfFv5byBJdMC6x2mep2nuU3X61VM7kyDt8NR7l5xGb6TJ/mvaEEBDIm4EHHfXOj/HwiRl7QB+asV2U82psDAo2qA7Q0nctIjZdpJG/oEZE+vnT8l6vfbEFqR0ApS8m8zQPsMGkxkOY6wBoF9obm2huwPGvD7SDAAAAAGrDY9IAAeIFu1IAAGHScvU+MA2LAgAAAAABWVo="

    /// 性能夹具：2 MiB 输出（4096 字节伪随机 + 4096 字节 0 重复 256 次），
    /// CRC64 校验，Python lzma preset=6 生成（2026-12）。
    static let perfCRC64Base64 =
        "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"

    static let aeaXZBase64 =
        "/Td6WFoAAATm1rRGAgAhAQgAAADYDyMT4Cn2AwldACDgvGJ3A1PhS8CMH2WSFnAxRA4Dw7uG9K6Xyzfl04VGGIQi9AfA9rndxlm00D/Bmort/u3tUuuuznVLG5Lne5wAFzA/2K81HKqPN8p/hWYFLsRmXdCIipZUCwPAQLMyPRNr+Xkhh5ng+8Pk7deCQBp49ScHDoZTgoEiapkBbFadzOlMU4HLcVUIlPd6ct6QJP88mH4pA5vaXPJ9FqjMe/xc3z5l2tbGFEp3FYNzXv5BUVbEzF2Gd2wX2cTsGHNVJnpzz0CxstNT0FZ9i3vbsoc8VnwX1IiyXyyLjIJ/wd4jm9gVtDklpFEYFpcnrT6iWTz3ScH6n1U77zscH7l2qpuNhskComYUXkk3bfn2Xonk4FEaMJV/8c3VFaIWbB/nFNE6pE+yZAujSSGWGTQHMIE16RFjqt8pD1BFYstX/gckbF0ML93wblhkLNEvcn2mmx1s9VjKhbX6LTip3S01skDLg1CreXqIBKWjNJqNyeTRjnKBTBY97I0DwV6sMFa14BakaVjiZLKrfYX/S198oJPxsfV8ZURGoN9x43gIdXrmXP+1TtAQw1KZTCp3O0/HogFqGaqzQw0uARwlT3NtLw2fiQVgzXTLzBAbs4aid9AhBi0/oVhGZZ1hselBJBnfLcsltv+nEOaJD82vfp0K2iRjXjft1PiCRnCf4zHCmC5ns9FyH7XlkPcxbmS+p7TUNipi4BFdTywk3JF80zquKlDzGffdY3YVSFcSaXXCRr5F1bEmi2P491vJbTQeiCqe0ybb2m2FD534HHozpOSm71J5dn6GsTMna74qtyGB7b1Ds1qlAUBpFcRCU+bDOcOAvnqX6TcMalx4N7EaTcbEzWLkTMifHk4aWjlEI72ADCinFojZUapCV4f2jgP5ccqftdeydb+I1dU/NnHqqfpWKmjzrInH0b0dJWGvydShursEZYmFuwr+ooAzcqS5ipBW0PVBw3gPN03QirN0Ll4CUGU7rnNAmwIysPIEuCVPG4GBdHEShBgEJ+2CGpGFbHHOXYT0k4NBa4iLcAAAAAD8qMFZAOgqkwABpQb3UwAA1x+PcLHEZ/sCAAAAAARZWg=="
}

final class XZStreamDecoderTests: XCTestCase {

    private let smallExpectedText =
        String(repeating: "MiniXcode XZ check fixture 0123456789\n", count: 40)

    private func assertDecodeFails(
        _ data: Data,
        expectedSize: UInt64? = nil,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertThrowsError(
            try XZStreamDecoder.decode(data, expectedSize: expectedSize, context: "fixture"),
            file: file, line: line
        ) { error in
            guard case XcodeArchiveError.decompressionFailed = error else {
                XCTFail("expected decompressionFailed, got \(error)", file: file, line: line)
                return
            }
        }
    }

    func testDecodesAllXZCheckTypes() throws {
        let expected = Data(smallExpectedText.utf8)
        let fixtures: [(String, String)] = [
            ("none", XZTestFixtures.smallNoneBase64),
            ("crc32", XZTestFixtures.smallCRC32Base64),
            ("crc64", XZTestFixtures.smallCRC64Base64),
            ("sha256", XZTestFixtures.smallSHA256Base64),
        ]
        for (name, base64) in fixtures {
            let data = try XCTUnwrap(Data(base64Encoded: base64), "fixture \(name)")
            let decoded = try XZStreamDecoder.decode(
                data, expectedSize: UInt64(expected.count), context: "\(name) check fixture"
            )
            XCTAssertEqual(decoded, expected, name)
        }
    }

    func testDecodesMultiBlockAndConcatenatedStreams() throws {
        var expected = Data(count: 5000)
        expected.withUnsafeMutableBytes { raw in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            for index in 0..<5000 {
                base[index] = UInt8(truncatingIfNeeded: index &* 37 &+ 11)
            }
        }
        let multi = try XCTUnwrap(Data(base64Encoded: XZTestFixtures.multiBlockBase64))
        let decodedMulti = try XZStreamDecoder.decode(
            multi, expectedSize: 5000, context: "multi-block fixture"
        )
        XCTAssertEqual(decodedMulti, expected)

        // 两个独立 XZ 流拼接（CRC32 + CRC64），解码结果应顺序拼接。
        let first = try XCTUnwrap(Data(base64Encoded: XZTestFixtures.smallCRC32Base64))
        let second = try XCTUnwrap(Data(base64Encoded: XZTestFixtures.smallCRC64Base64))
        var concatenated = first
        concatenated.append(second)
        let small = Data(smallExpectedText.utf8)
        let decodedConcat = try XZStreamDecoder.decode(
            concatenated, expectedSize: UInt64(small.count * 2), context: "concatenated fixture"
        )
        XCTAssertEqual(decodedConcat, small + small)
    }

    func testDecodesLZMA2UncompressedChunks() throws {
        var state: UInt32 = 123_456_789
        var expected = Data()
        for _ in 0..<400 {
            state = state &* 1_664_525 &+ 1_013_904_223
            expected.append(UInt8((state >> 24) & 0xFF))
        }
        let data = try XCTUnwrap(Data(base64Encoded: XZTestFixtures.lcgBase64))
        let decoded = try XZStreamDecoder.decode(
            data, expectedSize: UInt64(expected.count), context: "LCG uncompressed chunk fixture"
        )
        XCTAssertEqual(decoded, expected)
    }

    func testRejectsCorruptTruncatedAndOversizeStreams() throws {
        let valid = try XCTUnwrap(Data(base64Encoded: XZTestFixtures.smallCRC64Base64))
        XCTAssertTrue(XZStreamDecoder.hasXZMagic(valid))
        XCTAssertFalse(XZStreamDecoder.hasXZMagic(Data("not xz".utf8)))

        var corruptFooter = valid
        corruptFooter[corruptFooter.count - 1] = corruptFooter[corruptFooter.count - 1] ^ 0xFF
        assertDecodeFails(corruptFooter, expectedSize: UInt64(smallExpectedText.utf8.count))

        var corruptPayload = valid
        let payloadIndex = valid.count / 2
        corruptPayload[payloadIndex] = corruptPayload[payloadIndex] ^ 0x5A
        assertDecodeFails(corruptPayload, expectedSize: UInt64(smallExpectedText.utf8.count))

        let truncated = Data(valid.prefix(valid.count - 5))
        assertDecodeFails(truncated, expectedSize: UInt64(smallExpectedText.utf8.count))

        assertDecodeFails(Data("not xz".utf8))

        XCTAssertThrowsError(
            try XZStreamDecoder.decode(
                valid,
                expectedSize: UInt64(XZStreamDecoder.maxDecodedBytes) + 1,
                context: "oversize"
            )
        ) { error in
            guard case XcodeArchiveError.decompressionFailed = error else {
                XCTFail("expected decompressionFailed, got \(error)")
                return
            }
        }
    }
}
