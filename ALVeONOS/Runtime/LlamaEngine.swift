#if canImport(llama)
import Foundation
import llama

/// Moteur d'inférence llama.cpp (GGUF, Metal). Tout le code qui touche à l'API C de llama.cpp est ici :
/// si l'API change, c'est le seul fichier à adapter.
final class LlamaEngine: InferenceEngine, @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.alveon.llama", qos: .userInitiated)

    private var model: OpaquePointer?
    private var ctx: OpaquePointer?
    private var vocab: OpaquePointer?
    private var config = EngineConfig()
    private var cachedTokens: [llama_token] = []
    private var loadedInfo: LoadedModelInfo?
    private var backendReady = false

    var info: LoadedModelInfo? { queue.sync { loadedInfo } }
    var isLoaded: Bool { queue.sync { ctx != nil } }
    var contextSize: Int { queue.sync { config.contextSize } }

    deinit { unloadSync() }

    // MARK: Chargement

    func load(modelURL: URL, config: EngineConfig) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            queue.async {
                do {
                    try self.loadSync(modelURL: modelURL, config: config)
                    cont.resume()
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }

    func unload() async {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            queue.async {
                self.unloadSync()
                cont.resume()
            }
        }
    }

    private func loadSync(modelURL: URL, config: EngineConfig) throws {
        unloadSync()
        if !backendReady {
            llama_backend_init()
            backendReady = true
        }

        var mparams = llama_model_default_params()
        #if targetEnvironment(simulator)
        mparams.n_gpu_layers = 0
        #else
        mparams.n_gpu_layers = Int32(config.gpuLayers)
        #endif
        // llama.cpp b11429+ : use_mmap removed → load_mode
        mparams.load_mode = LLAMA_LOAD_MODE_MMAP

        guard let m = llama_model_load_from_file(modelURL.path, mparams) else {
            throw EngineError.loadFailed("fichier GGUF illisible ou architecture non supportée")
        }

        var cparams = llama_context_default_params()
        cparams.n_ctx = UInt32(config.contextSize)
        cparams.n_batch = UInt32(config.batchSize)
        cparams.n_ubatch = UInt32(config.batchSize)
        cparams.n_threads = Int32(config.threads)
        cparams.n_threads_batch = Int32(config.threads)

        guard let c = llama_init_from_model(m, cparams) else {
            llama_model_free(m)
            throw EngineError.contextFailed
        }

        self.model = m
        self.ctx = c
        self.vocab = llama_model_get_vocab(m)
        self.config = config
        self.cachedTokens = []

        let size = (try? FileManager.default.attributesOfItem(atPath: modelURL.path)[.size] as? Int64) ?? 0
        self.loadedInfo = LoadedModelInfo(
            name: modelURL.deletingPathExtension().lastPathComponent,
            path: modelURL.path,
            contextTrain: Int(llama_model_n_ctx_train(m)),
            sizeBytes: size
        )
    }

    private func unloadSync() {
        if let c = ctx { llama_free(c) }
        if let m = model { llama_model_free(m) }
        ctx = nil
        model = nil
        vocab = nil
        cachedTokens = []
        loadedInfo = nil
    }

    // MARK: Génération

    func generate(messages: [ChatMessage], params: GenerationParams) -> AsyncThrowingStream<GenerationEvent, Error> {
        let cancel = CancelToken()
        return AsyncThrowingStream { continuation in
            continuation.onTermination = { _ in cancel.cancel() }
            queue.async {
                do {
                    let stats = try self.generateSync(messages: messages, params: params, cancel: cancel) { text in
                        continuation.yield(.text(text))
                    }
                    continuation.yield(.finished(stats))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }

    func tokenCount(_ text: String) -> Int {
        queue.sync {
            guard vocab != nil else { return max(1, text.utf8.count / 3) }
            return tokenize(text, parseSpecial: true).count
        }
    }

    private func generateSync(
        messages: [ChatMessage],
        params: GenerationParams,
        cancel: CancelToken,
        emit: (String) -> Void
    ) throws -> GenerationStats {
        guard let ctx, let model, let vocab else { throw EngineError.notLoaded }

        var stats = GenerationStats()
        let prompt = formatPrompt(messages: messages, model: model)

        var tokens = tokenize(prompt, parseSpecial: true)
        if llama_vocab_get_add_bos(vocab), tokens.first != llama_vocab_bos(vocab) {
            tokens.insert(llama_vocab_bos(vocab), at: 0)
        }
        guard !tokens.isEmpty else { throw EngineError.tokenizeFailed }

        let nCtx = config.contextSize
        if tokens.count + 8 > nCtx {
            throw EngineError.contextOverflow(needed: tokens.count, available: nCtx)
        }
        let maxNew = min(params.maxTokens, nCtx - tokens.count - 1)

        // Réutilisation du cache KV : on ne ré-évalue que la partie du prompt qui a changé.
        var common = 0
        let limit = min(cachedTokens.count, tokens.count - 1)
        while common < limit && cachedTokens[common] == tokens[common] { common += 1 }

        let mem = llama_get_memory(ctx)
        if common < cachedTokens.count {
            if !llama_memory_seq_rm(mem, 0, llama_pos(common), -1) {
                llama_memory_clear(mem, true)
                common = 0
            }
        }
        stats.promptTokens = tokens.count
        stats.reusedTokens = common

        let sampler = makeSampler(params: params)
        defer { llama_sampler_free(sampler) }

        // Évaluation du prompt, par paquets de n_batch.
        let tPrompt = Date()
        var idx = common
        while idx < tokens.count {
            if cancel.isCancelled { cachedTokens = []; llama_memory_clear(mem, true); throw EngineError.cancelled }
            let end = min(idx + config.batchSize, tokens.count)
            var chunk = Array(tokens[idx..<end])
            let rc = chunk.withUnsafeMutableBufferPointer { buf -> Int32 in
                llama_decode(ctx, llama_batch_get_one(buf.baseAddress, Int32(buf.count)))
            }
            if rc != 0 {
                cachedTokens = []
                llama_memory_clear(mem, true)
                throw EngineError.decodeFailed(rc)
            }
            idx = end
        }
        stats.promptSeconds = Date().timeIntervalSince(tPrompt)
        cachedTokens = tokens

        // Boucle de génération.
        let tGen = Date()
        var pendingBytes: [UInt8] = []
        var produced = ""
        var generated = 0

        while generated < maxNew {
            if cancel.isCancelled { break }

            let tok = llama_sampler_sample(sampler, ctx, -1)
            if llama_vocab_is_eog(vocab, tok) { break }

            cachedTokens.append(tok)
            generated += 1

            pendingBytes.append(contentsOf: pieceBytes(tok))
            var chunkText: String?
            if let s = String(bytes: pendingBytes, encoding: .utf8) {
                chunkText = s
                pendingBytes.removeAll(keepingCapacity: true)
            } else if pendingBytes.count > 8 {
                chunkText = String(decoding: pendingBytes, as: UTF8.self)
                pendingBytes.removeAll(keepingCapacity: true)
            }

            var shouldStop = false
            if let text = chunkText, !text.isEmpty {
                emit(text)
                produced += text
                if params.stop.contains(where: { produced.hasSuffix($0) || produced.contains($0) }) {
                    shouldStop = true
                }
            }

            var next = tok
            let rc = withUnsafeMutablePointer(to: &next) { p -> Int32 in
                llama_decode(ctx, llama_batch_get_one(p, 1))
            }
            if rc != 0 {
                cachedTokens = []
                llama_memory_clear(mem, true)
                throw EngineError.decodeFailed(rc)
            }
            if shouldStop { break }
        }

        if !pendingBytes.isEmpty {
            emit(String(decoding: pendingBytes, as: UTF8.self))
        }
        stats.generatedTokens = generated
        stats.generationSeconds = Date().timeIntervalSince(tGen)
        return stats
    }

    // MARK: Utilitaires llama.cpp

    private func makeSampler(params: GenerationParams) -> UnsafeMutablePointer<llama_sampler> {
        let sparams = llama_sampler_chain_default_params()
        let chain = llama_sampler_chain_init(sparams)!
        if params.repeatPenalty > 1.0 {
            // b11429 signature: (n_vocab, penalty_last_n, penalty_repeat, penalty_freq, penalty_present)
            let nVocab = vocab.map { llama_vocab_n_tokens($0) } ?? 0
            llama_sampler_chain_add(chain, llama_sampler_init_penalties(nVocab, 64, params.repeatPenalty, 0, 0))
        }
        if params.temperature <= 0 {
            llama_sampler_chain_add(chain, llama_sampler_init_greedy())
        } else {
            llama_sampler_chain_add(chain, llama_sampler_init_top_k(params.topK))
            llama_sampler_chain_add(chain, llama_sampler_init_top_p(params.topP, 1))
            llama_sampler_chain_add(chain, llama_sampler_init_min_p(params.minP, 1))
            llama_sampler_chain_add(chain, llama_sampler_init_temp(params.temperature))
            llama_sampler_chain_add(chain, llama_sampler_init_dist(params.seed))
        }
        return chain
    }

    private func tokenize(_ text: String, parseSpecial: Bool) -> [llama_token] {
        guard let vocab else { return [] }
        let textLen = Int32(text.utf8.count)
        var buf = [llama_token](repeating: 0, count: text.utf8.count + 16)
        var n = llama_tokenize(vocab, text, textLen, &buf, Int32(buf.count), false, parseSpecial)
        if n < 0 {
            buf = [llama_token](repeating: 0, count: Int(-n))
            n = llama_tokenize(vocab, text, textLen, &buf, Int32(buf.count), false, parseSpecial)
        }
        return Array(buf.prefix(Int(max(n, 0))))
    }

    private func pieceBytes(_ token: llama_token) -> [UInt8] {
        guard let vocab else { return [] }
        var buf = [CChar](repeating: 0, count: 64)
        var n = llama_token_to_piece(vocab, token, &buf, Int32(buf.count), 0, true)
        if n < 0 {
            buf = [CChar](repeating: 0, count: Int(-n))
            n = llama_token_to_piece(vocab, token, &buf, Int32(buf.count), 0, true)
        }
        return buf.prefix(Int(max(n, 0))).map { UInt8(bitPattern: $0) }
    }

    /// Gabarit de chat : celui du GGUF s'il est reconnu par llama.cpp, sinon ChatML (Qwen).
    private func formatPrompt(messages: [ChatMessage], model: OpaquePointer) -> String {
        let prepared = PromptTemplates.prepare(messages: messages, disableThinking: config.disableThinking, modelName: loadedInfo?.name ?? "")

        if let tmpl = llama_model_chat_template(model, nil) {
            var cRoles: [UnsafeMutablePointer<CChar>?] = []
            var cContents: [UnsafeMutablePointer<CChar>?] = []
            var cMessages: [llama_chat_message] = []
            for m in prepared {
                let r = strdup(m.role.rawValue)
                let c = strdup(m.content)
                cRoles.append(r)
                cContents.append(c)
                cMessages.append(llama_chat_message(role: UnsafePointer(r), content: UnsafePointer(c)))
            }
            defer {
                cRoles.forEach { free($0) }
                cContents.forEach { free($0) }
            }

            var capacity = max(4096, prepared.reduce(0) { $0 + $1.content.utf8.count } * 2 + 512)
            var out = [CChar](repeating: 0, count: capacity)
            var written = llama_chat_apply_template(tmpl, cMessages, cMessages.count, true, &out, Int32(capacity))
            if written > Int32(capacity) {
                capacity = Int(written) + 1
                out = [CChar](repeating: 0, count: capacity)
                written = llama_chat_apply_template(tmpl, cMessages, cMessages.count, true, &out, Int32(capacity))
            }
            if written > 0 {
                let bytes = out.prefix(Int(written)).map { UInt8(bitPattern: $0) }
                return String(decoding: bytes, as: UTF8.self)
            }
        }
        return PromptTemplates.chatML(prepared)
    }
}
#endif
