import XCTest
@testable import MiniXcode

/// Necessary functional tests: Metal template generation
/// (.metal vertex/fragment/compute skeletons and the Swift
/// MetalKit / compute skeletons whose entry names and binding
/// indices must line up), .metal source scanning (kernel /
/// vertex / fragment entries, [[buffer]] / [[texture]] /
/// [[sampler]] bindings), validation (duplicate entry names,
/// missing entries, duplicate/out-of-range/malformed binding
/// indices, unpaired stages), and Swift cross-checks
/// (makeFunction names, set*Buffer/Texture indices).
/// Compiling a .metallib is intentionally not covered: the
/// local backend has no Metal compiler yet, and these
/// templates/checks must not pretend otherwise.
final class MetalShaderTests: XCTestCase {

    private func codes(
        _ report: MXMetalShaderReport
    ) -> Set<MXMetalIssueCode> {
        Set(report.issues.map(\.code))
    }

    private func codes(
        _ issues: [MXMetalIssue]
    ) -> Set<MXMetalIssueCode> {
        Set(issues.map(\.code))
    }

    // MARK: - 模板生成与自洽

    func testRenderTemplateAnalyzesCleanWithExpectedBindings() {
        let options = MXMetalTemplateOptions(baseName: "Triangle")
        let source = MXMetalTemplates.metalRenderSource(options)
        let report = MXMetalShaderAnalyzer.analyze(source)

        XCTAssertTrue(report.isValid, "\(report.issues)")
        XCTAssertTrue(report.issues.isEmpty, "\(report.issues)")
        XCTAssertEqual(report.entryPoints.map(\.name),
                       ["triangleVertex", "triangleFragment"])
        XCTAssertEqual(report.entryPoints.map(\.kind),
                       [.vertex, .fragment])
        XCTAssertEqual(report.entryPoints[0].returnType,
                       "TriangleVertexOut")
        XCTAssertEqual(report.entryPoints[1].returnType, "float4")
        XCTAssertTrue(report.includes.contains("metal_stdlib"))
        XCTAssertTrue(report.usesMetalNamespace)
        XCTAssertTrue(report.structNames.contains("TriangleUniforms"))
        XCTAssertTrue(report.structNames.contains("TriangleVertexOut"))

        let vertex = report.functions(of: .vertex)[0]
        XCTAssertEqual(vertex.bindings.count, 1)
        XCTAssertEqual(vertex.bindings[0].kind, .buffer)
        XCTAssertEqual(vertex.bindings[0].index, 0)
        XCTAssertEqual(vertex.bindings[0].parameterName, "positions")

        let fragment = report.functions(of: .fragment)[0]
        XCTAssertTrue(fragment.hasStageIn)
        XCTAssertEqual(
            fragment.bindings.map { "\($0.kind.rawValue)-\($0.index ?? -1)" },
            ["buffer-0", "texture-0", "sampler-0"]
        )
        XCTAssertEqual(
            fragment.bindings.map(\.parameterName),
            ["uniforms", "colorTexture", "colorSampler"]
        )
    }

    func testComputeAndCombinedTemplatesAnalyzeClean() {
        let options = MXMetalTemplateOptions(baseName: "Blur")
        let compute = MXMetalShaderAnalyzer.analyze(
            MXMetalTemplates.metalComputeSource(options)
        )
        XCTAssertTrue(compute.issues.isEmpty, "\(compute.issues)")
        XCTAssertEqual(compute.entryPoints.map(\.name), ["blurKernel"])
        XCTAssertEqual(compute.entryPoints[0].kind, .kernel)
        XCTAssertEqual(compute.entryPoints[0].returnType, "void")
        XCTAssertEqual(
            compute.bindings.map(\.index), [0, 1, 2]
        )
        XCTAssertEqual(
            compute.bindings.map(\.parameterName),
            ["input", "output", "count"]
        )

        let combined = MXMetalShaderAnalyzer.analyze(
            MXMetalTemplates.metalCombinedSource(options)
        )
        XCTAssertTrue(combined.issues.isEmpty, "\(combined.issues)")
        XCTAssertEqual(combined.entryPoints.count, 3)
        // 合一文件只引入一次 metal_stdlib。
        XCTAssertEqual(
            combined.includes.filter { $0 == "metal_stdlib" }.count,
            1
        )
    }

    func testTemplateOptionVariantsStayConsistent() {
        for includeTexture in [true, false] {
            for includeUniform in [true, false] {
                let options = MXMetalTemplateOptions(
                    baseName: "Quad",
                    includeTexture: includeTexture,
                    includeUniformBuffer: includeUniform
                )
                let metal = MXMetalTemplates
                    .metalRenderSource(options)
                let report = MXMetalShaderAnalyzer.analyze(metal)
                XCTAssertTrue(
                    report.issues.isEmpty,
                    "texture=\(includeTexture) "
                        + "uniform=\(includeUniform): "
                        + "\(report.issues)"
                )
                XCTAssertEqual(
                    metal.contains("[[texture(0)]]"),
                    includeTexture
                )
                XCTAssertEqual(
                    metal.contains("QuadUniforms"),
                    includeUniform
                )
                let swift = MXMetalTemplates
                    .swiftMetalKitSource(options)
                XCTAssertEqual(
                    swift.contains("setFragmentTexture"),
                    includeTexture
                )
                XCTAssertEqual(
                    swift.contains("setFragmentBuffer"),
                    includeUniform
                )
                let cross = MXMetalShaderAnalyzer.crossCheck(
                    metalSource: metal, swiftSource: swift
                )
                XCTAssertTrue(
                    cross.isEmpty,
                    "texture=\(includeTexture) "
                        + "uniform=\(includeUniform): \(cross)"
                )
            }
        }
    }

    func testSwiftSkeletonsCrossCheckCleanAgainstMetal() {
        let options = MXMetalTemplateOptions(baseName: "Triangle")
        let renderCross = MXMetalShaderAnalyzer.crossCheck(
            metalSource: MXMetalTemplates.metalRenderSource(options),
            swiftSource: MXMetalTemplates.swiftMetalKitSource(options)
        )
        XCTAssertTrue(renderCross.isEmpty, "\(renderCross)")

        let computeCross = MXMetalShaderAnalyzer.crossCheck(
            metalSource: MXMetalTemplates.metalComputeSource(options),
            swiftSource: MXMetalTemplates.swiftComputeSource(options)
        )
        XCTAssertTrue(computeCross.isEmpty, "\(computeCross)")

        let combinedCross = MXMetalShaderAnalyzer.crossCheck(
            metalSource: MXMetalTemplates.metalCombinedSource(options),
            swiftSource: MXMetalTemplates.swiftMetalKitSource(options)
                + "\n"
                + MXMetalTemplates.swiftComputeSource(options)
        )
        XCTAssertTrue(combinedCross.isEmpty, "\(combinedCross)")
    }

    func testSwiftSkeletonHonestAboutMetallibAndIO16() {
        let options = MXMetalTemplateOptions()
        let swift = MXMetalTemplates.swiftMetalKitSource(options)
        XCTAssertTrue(swift.contains("makeDefaultLibrary()"))
        XCTAssertTrue(swift.contains("MTKView"))
        XCTAssertTrue(swift.contains("makeFunction"))
        XCTAssertTrue(swift.contains("triangleVertex"))
        XCTAssertTrue(swift.contains("triangleFragment"))
        // 加载不到 metallib 时有失败分支，不是强解包崩溃。
        XCTAssertFalse(swift.contains("makeDefaultLibrary()!"))
        XCTAssertTrue(swift.contains("return nil"))

        let banner = MXMetalShaderHonesty.banner(chinese: true)
        XCTAssertTrue(banner.contains("metallib"))
        XCTAssertTrue(banner.contains("静态检查"))
        let notes = MXMetalShaderHonesty.notes
        XCTAssertTrue(notes.contains { $0.id == "ios16" })
        XCTAssertTrue(
            notes.first { $0.id == "ios16" }?
                .body(chinese: false).contains("iOS 16") ?? false
        )
        for note in notes {
            XCTAssertFalse(note.title(chinese: true).isEmpty)
            XCTAssertFalse(note.title(chinese: false).isEmpty)
            XCTAssertFalse(note.body(chinese: true).isEmpty)
            XCTAssertFalse(note.body(chinese: false).isEmpty)
        }
    }

    func testBaseNameSanitization() {
        XCTAssertEqual(
            MXMetalTemplates.sanitizedTypeName("my shader!"),
            "MyShader"
        )
        XCTAssertEqual(
            MXMetalTemplates.sanitizedTypeName("123abc"),
            "Shader123abc"
        )
        XCTAssertEqual(
            MXMetalTemplates.sanitizedTypeName(""), "Shader"
        )
        XCTAssertEqual(
            MXMetalTemplates.sanitizedTypeName("---"), "Shader"
        )
        XCTAssertEqual(
            MXMetalTemplates.sanitizedTypeName("kernel"),
            "KernelShader"
        )
        let options = MXMetalTemplateOptions(baseName: "my shader")
        XCTAssertEqual(options.typeName, "MyShader")
        XCTAssertEqual(options.vertexFunctionName, "myShaderVertex")
        XCTAssertEqual(
            options.fragmentFunctionName, "myShaderFragment"
        )
        XCTAssertEqual(options.kernelFunctionName, "myShaderKernel")
        // 清洗后的名字生成的模板仍能通过检查。
        let report = MXMetalShaderAnalyzer.analyze(
            MXMetalTemplates.metalCombinedSource(options)
        )
        XCTAssertTrue(report.issues.isEmpty, "\(report.issues)")
    }

    func testTemplateCatalogFileNamesAndSources() {
        let options = MXMetalTemplateOptions(baseName: "Wave")
        for kind in MXMetalTemplateKind.allCases {
            let name = kind.suggestedFileName(options: options)
            XCTAssertTrue(
                name.hasSuffix(
                    kind.isMetalSource ? ".metal" : ".swift"
                ),
                name
            )
            let source = kind.source(options: options)
            XCTAssertFalse(source.isEmpty, kind.rawValue)
            XCTAssertTrue(source.hasSuffix("\n"), kind.rawValue)
            if kind.isMetalSource {
                let report = MXMetalShaderAnalyzer.analyze(source)
                XCTAssertTrue(
                    report.issues.isEmpty,
                    "\(kind.rawValue): \(report.issues)"
                )
            } else {
                XCTAssertTrue(
                    source.contains("import Metal"),
                    kind.rawValue
                )
            }
            XCTAssertFalse(kind.title(chinese: true).isEmpty)
            XCTAssertFalse(kind.title(chinese: false).isEmpty)
            XCTAssertFalse(kind.detail(chinese: true).isEmpty)
            XCTAssertFalse(kind.detail(chinese: false).isEmpty)
        }
    }

    // MARK: - 扫描

    func testScanEntriesBindingsAndLineNumbers() {
        let source = """
        #include <metal_stdlib>
        using namespace metal;

        struct Out { float4 position [[position]]; };

        vertex Out vMain(const device float4 *pos [[buffer(2)]],
                         uint vid [[vertex_id]])
        {
            Out out;
            out.position = pos[vid];
            return out;
        }

        fragment float4 fMain(
            Out in [[stage_in]],
            texture2d<float, access::sample> tex [[texture(3)]],
            sampler smp [[sampler(1)]])
        {
            return tex.sample(smp, float2(0.5));
        }

        kernel void kMain(device float *data [[buffer(0)]],
                          uint gid [[thread_position_in_grid]])
        {
            data[gid] = 1.0;
        }
        """
        let report = MXMetalShaderAnalyzer.analyze(source)
        XCTAssertTrue(report.issues.isEmpty, "\(report.issues)")
        XCTAssertEqual(report.entryPoints.map(\.name),
                       ["vMain", "fMain", "kMain"])
        XCTAssertEqual(report.entryPoints[0].line, 6)
        XCTAssertEqual(report.entryPoints[0].bindings[0].index, 2)
        XCTAssertEqual(
            report.entryPoints[0].bindings[0].parameterName, "pos"
        )
        // texture2d<float, access::sample> 里的逗号不能把
        // 参数切成两半。
        let fragment = report.entryPoints[1]
        XCTAssertEqual(fragment.parameters.count, 3)
        XCTAssertEqual(
            fragment.bindings.map { "\($0.kind.rawValue)-\($0.index ?? -1)" },
            ["texture-3", "sampler-1"]
        )
        XCTAssertTrue(fragment.hasStageIn)
        XCTAssertEqual(report.structNames, ["Out"])
    }

    func testCommentsStringsAndPreprocessorDoNotFoolScanner() {
        let source = """
        #include <metal_stdlib>
        #define FAKE kernel void fakeKernel() {}
        // kernel void commentedKernel(device float *x [[buffer(9)]]) {}
        /* vertex float4 blockVertex() { return float4(0); } */
        using namespace metal;
        kernel void realKernel(device float *data [[buffer(0)]])
        {
            const char *text = "fragment float4 fake() [[texture(9)]]";
            data[0] = 1.0;
        }
        """
        let report = MXMetalShaderAnalyzer.analyze(source)
        XCTAssertEqual(report.entryPoints.map(\.name), ["realKernel"])
        XCTAssertEqual(report.bindings.count, 1)
        XCTAssertEqual(report.bindings[0].index, 0)
        XCTAssertTrue(report.issues.isEmpty, "\(report.issues)")
    }

    func testDeclarationPlusDefinitionIsNotDuplicate() {
        let source = """
        #include <metal_stdlib>
        using namespace metal;
        kernel void work(device float *data [[buffer(0)]]);
        kernel void work(device float *data [[buffer(0)]])
        {
            data[0] = 1.0;
        }
        """
        let report = MXMetalShaderAnalyzer.analyze(source)
        XCTAssertEqual(report.functions.count, 2)
        XCTAssertEqual(report.entryPoints.count, 1)
        XCTAssertFalse(
            codes(report).contains(.duplicateFunctionName)
        )
        // 声明本身有警告（makeFunction 找不到声明），
        // 但不算错误。
        XCTAssertTrue(report.isValid)
        XCTAssertTrue(
            codes(report).contains(.declarationWithoutBody)
        )
    }

    // MARK: - 校验

    func testMissingEntryAndExpectedEntry() {
        let empty = MXMetalShaderAnalyzer.analyze(
            "#include <metal_stdlib>\nusing namespace metal;\n"
        )
        XCTAssertFalse(empty.isValid)
        XCTAssertTrue(codes(empty).contains(.noEntryPoint))

        let report = MXMetalShaderAnalyzer.analyze(
            MXMetalTemplates.metalComputeSource(
                MXMetalTemplateOptions(baseName: "A")
            ),
            expectedEntryPoints: ["aKernel", "missingVertex"]
        )
        XCTAssertFalse(report.isValid)
        XCTAssertTrue(
            codes(report).contains(.missingExpectedEntry)
        )
        let missing = report.issues.first {
            $0.code == .missingExpectedEntry
        }
        XCTAssertTrue(
            missing?.message(chinese: false)
                .contains("missingVertex") ?? false
        )
    }

    func testDuplicateEntryNameIsError() {
        let source = """
        #include <metal_stdlib>
        using namespace metal;
        kernel void work(device float *a [[buffer(0)]]) { a[0] = 1; }
        vertex float4 work(uint vid [[vertex_id]])
        {
            return float4(0);
        }
        fragment float4 frag() { return float4(1); }
        """
        let report = MXMetalShaderAnalyzer.analyze(source)
        XCTAssertFalse(report.isValid)
        XCTAssertTrue(
            codes(report).contains(.duplicateFunctionName)
        )
    }

    func testDuplicateBindingIndexScopedPerFunctionAndKind() {
        let duplicate = """
        #include <metal_stdlib>
        using namespace metal;
        kernel void work(device float *a [[buffer(0)]],
                         device float *b [[buffer(0)]])
        {
            a[0] = b[0];
        }
        """
        let report = MXMetalShaderAnalyzer.analyze(duplicate)
        XCTAssertFalse(report.isValid)
        XCTAssertTrue(
            codes(report).contains(.duplicateBindingIndex)
        )

        // 跨阶段同索引、同一函数不同种类同索引都合法。
        let legal = """
        #include <metal_stdlib>
        using namespace metal;
        vertex float4 vMain(const device float4 *p [[buffer(0)]],
                            uint vid [[vertex_id]])
        {
            return p[vid];
        }
        fragment float4 fMain(
            constant float4 &color [[buffer(0)]],
            texture2d<float> tex [[texture(0)]],
            sampler smp [[sampler(0)]])
        {
            return color;
        }
        """
        let legalReport = MXMetalShaderAnalyzer.analyze(legal)
        XCTAssertTrue(
            legalReport.issues.isEmpty, "\(legalReport.issues)"
        )
    }

    func testMalformedAndOutOfRangeBindings() {
        let source = """
        #include <metal_stdlib>
        using namespace metal;
        kernel void work(device float *a [[buffer]],
                         device float *b [[buffer(x)]],
                         device float *c [[buffer(31)]],
                         texture2d<float> t [[texture(128)]],
                         sampler s [[sampler(16)]])
        {
            a[0] = 1;
        }
        """
        let report = MXMetalShaderAnalyzer.analyze(source)
        XCTAssertFalse(report.isValid)
        XCTAssertEqual(
            report.issues.filter {
                $0.code == .malformedBinding
            }.count,
            2
        )
        XCTAssertEqual(
            report.issues.filter {
                $0.code == .bindingIndexOutOfRange
            }.count,
            3
        )
        XCTAssertEqual(
            report.bindings.filter { $0.index == nil }.count, 2
        )

        // 边界值本身合法。
        let boundary = """
        #include <metal_stdlib>
        using namespace metal;
        kernel void work(device float *a [[buffer(30)]],
                         texture2d<float> t [[texture(127)]],
                         sampler s [[sampler(15)]])
        {
            a[0] = 1;
        }
        """
        let boundaryReport = MXMetalShaderAnalyzer.analyze(boundary)
        XCTAssertTrue(
            boundaryReport.issues.isEmpty,
            "\(boundaryReport.issues)"
        )
    }

    func testReturnTypeAndPairingRules() {
        let badKernel = """
        #include <metal_stdlib>
        using namespace metal;
        kernel float work() { return 1.0; }
        """
        XCTAssertTrue(
            codes(MXMetalShaderAnalyzer.analyze(badKernel))
                .contains(.kernelNonVoidReturn)
        )

        let badVertex = """
        #include <metal_stdlib>
        using namespace metal;
        vertex void vMain() {}
        fragment float4 fMain() { return float4(1); }
        """
        XCTAssertTrue(
            codes(MXMetalShaderAnalyzer.analyze(badVertex))
                .contains(.vertexVoidReturn)
        )

        let vertexOnly = """
        #include <metal_stdlib>
        using namespace metal;
        vertex float4 vMain() { return float4(0); }
        """
        let vertexReport = MXMetalShaderAnalyzer.analyze(vertexOnly)
        XCTAssertTrue(vertexReport.isValid)
        XCTAssertTrue(
            codes(vertexReport).contains(.unpairedVertex)
        )

        let fragmentOnly = """
        #include <metal_stdlib>
        using namespace metal;
        fragment float4 fMain() { return float4(1); }
        """
        XCTAssertTrue(
            codes(MXMetalShaderAnalyzer.analyze(fragmentOnly))
                .contains(.unpairedFragment)
        )
    }

    func testOrphanBindingMissingIncludeAndUnbalanced() {
        let orphan = """
        using namespace metal;
        float helper(constant float4 &color [[buffer(0)]])
        {
            return color.r;
        }
        kernel void work(device float *a [[buffer(0)]])
        {
            a[0] = helper(float4(1));
        }
        """
        let report = MXMetalShaderAnalyzer.analyze(orphan)
        XCTAssertTrue(codes(report).contains(.orphanBinding))
        XCTAssertTrue(
            codes(report).contains(.missingMetalStdlibInclude)
        )
        // 两者都是警告，不拦静态检查通过。
        XCTAssertTrue(report.isValid)

        let unbalanced = """
        #include <metal_stdlib>
        using namespace metal;
        kernel void work(device float *a [[buffer(0)]])
        {
            a[0] = (1.0;
        }
        """
        let unbalancedReport = MXMetalShaderAnalyzer
            .analyze(unbalanced)
        XCTAssertFalse(unbalancedReport.isValid)
        XCTAssertTrue(
            codes(unbalancedReport)
                .contains(.unbalancedParentheses)
        )

        let unbalancedBraces = unbalanced + "\n}\n"
        XCTAssertTrue(
            codes(MXMetalShaderAnalyzer.analyze(unbalancedBraces))
                .contains(.unbalancedBraces)
        )
    }

    func testDuplicateParameterName() {
        let source = """
        #include <metal_stdlib>
        using namespace metal;
        kernel void work(device float *data [[buffer(0)]],
                         device float *data [[buffer(1)]])
        {
            data[0] = 1;
        }
        """
        let report = MXMetalShaderAnalyzer.analyze(source)
        XCTAssertFalse(report.isValid)
        XCTAssertTrue(
            codes(report).contains(.duplicateParameterName)
        )
    }

    // MARK: - Swift 扫描与交叉检查

    func testScanSwiftReferences() {
        let swift = """
        import Metal
        // let ignored = library.makeFunction(name: "ghost")
        let vertex = library.makeFunction(name: "vMain")
        let dynamic = library.makeFunction(name: entryName)
        encoder.setVertexBuffer(
            buffer, offset: 0, index: 2)
        encoder.setFragmentTexture(texture, index: 3)
        encoder.setFragmentSamplerState(sampler, index: 1)
        computeEncoder.setBuffer(data, offset: 0, index: slot)
        """
        let references = MXMetalShaderAnalyzer
            .scanSwiftReferences(swift)
        let names = references.filter { $0.kind == .functionName }
        XCTAssertEqual(names.count, 2)
        XCTAssertEqual(names[0].functionName, "vMain")
        XCTAssertNil(names[1].functionName)

        let vertexBuffer = references.first {
            $0.callName == "setVertexBuffer"
        }
        XCTAssertEqual(vertexBuffer?.stage, .vertex)
        XCTAssertEqual(vertexBuffer?.kind, .buffer)
        XCTAssertEqual(vertexBuffer?.index, 2)

        let texture = references.first {
            $0.callName == "setFragmentTexture"
        }
        XCTAssertEqual(texture?.stage, .fragment)
        XCTAssertEqual(texture?.index, 3)

        // 变量 index 看不出值，记 nil 待跳过对照。
        let compute = references.first {
            $0.callName == "setBuffer"
        }
        XCTAssertEqual(compute?.stage, .compute)
        XCTAssertNil(compute?.index)
    }

    func testCrossCheckFindsMismatches() {
        let metal = """
        #include <metal_stdlib>
        using namespace metal;
        vertex float4 vMain(const device float4 *p [[buffer(0)]],
                            uint vid [[vertex_id]])
        {
            return p[vid];
        }
        fragment float4 fMain(
            texture2d<float> tex [[texture(0)]])
        {
            return float4(1);
        }
        kernel void unusedKernel(device float *a [[buffer(0)]])
        {
            a[0] = 1;
        }
        """
        let swift = """
        let v = library.makeFunction(name: "vMain")
        let f = library.makeFunction(name: "typoFragment")
        encoder.setVertexBuffer(buffer, offset: 0, index: 1)
        encoder.setFragmentTexture(texture, index: 2)
        """
        let issues = MXMetalShaderAnalyzer.crossCheck(
            metalSource: metal, swiftSource: swift
        )
        let issueCodes = codes(issues)
        XCTAssertTrue(issueCodes.contains(.swiftFunctionNotFound))
        XCTAssertEqual(
            issues.filter {
                $0.code == .swiftBindingIndexUnmatched
            }.count,
            2
        )
        // fMain 与 unusedKernel 没被引用，只提示不报错。
        let unreferenced = issues.filter {
            $0.code == .entryNotReferencedFromSwift
        }
        XCTAssertEqual(unreferenced.count, 2)
        XCTAssertTrue(
            unreferenced.allSatisfy { $0.severity == .info }
        )
    }

    func testCrossCheckSkipsStageInVertexBuffers() {
        // stage_in 时 setVertexBuffer 的 index 对应顶点
        // 描述符布局，不是 [[buffer]]，不能误报。
        let metal = """
        #include <metal_stdlib>
        using namespace metal;
        struct VertexIn {
            float4 position [[attribute(0)]];
        };
        vertex float4 vMain(VertexIn in [[stage_in]])
        {
            return in.position;
        }
        fragment float4 fMain() { return float4(1); }
        """
        let swift = """
        let v = library.makeFunction(name: "vMain")
        let f = library.makeFunction(name: "fMain")
        encoder.setVertexBuffer(buffer, offset: 0, index: 0)
        """
        let issues = MXMetalShaderAnalyzer.crossCheck(
            metalSource: metal, swiftSource: swift
        )
        XCTAssertTrue(issues.isEmpty, "\(issues)")
    }

    func testSummaryAndBindingIdentity() {
        let report = MXMetalShaderAnalyzer.analyze(
            MXMetalTemplates.metalCombinedSource(
                MXMetalTemplateOptions(baseName: "Wave")
            )
        )
        XCTAssertTrue(
            report.summary(chinese: true).contains("顶点 1")
        )
        XCTAssertTrue(
            report.summary(chinese: false).contains("Vertex 1")
        )
        let ids = report.bindings.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
        for issue in report.issues {
            XCTAssertFalse(issue.message(chinese: true).isEmpty)
            XCTAssertFalse(issue.message(chinese: false).isEmpty)
        }
    }
}
