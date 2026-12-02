#if canImport(llama)
import Foundation
import llama

/// Moteur d'inférence llama.cpp (GGUF + Metal).
///
/// Tout le code qui touche à l'API C de llama.cpp est dans ce fichier. Il a été écrit contre
/// llama.h du tag b11429 (voir LLAMA_TAG dans le workflow) : si vous changez de version de
/// llama.cpp, c'est le seul fichier à revérifier.
final class LlamaEngine: InferenceEngine, @unchecked Sendable {
    // Les objets llama.cpp ne sont touchés que depuis cette file série.
    private let queue = DispatchQueue(label: "com.alveon.llama", qos: .userInitiated)

    // Copie lisible depuis n'importe quel thread sans attendre la file (évite de bloquer l'UI pendant une génération).
    private let stateLock = NSLock()
    private var publicInfo: LoadedModelInfo?
    private var publicContextSize = 4096
    private var publicLoaded = false

    private var model: OpaquePointer?
    private var ctx: OpaquePointer?
    private var vocab: OpaquePointer?
    private var config = EngineConfig()
    private var cachedTokens: [llama_token] = []
    private var backendReady = false

    var info: LoadedModelInfo? { stateLock.lock(); defer { stateLock.unlock() }; return publicInfo }
    var isLoaded: Bool { stateLock.lock(); defer { stateLock.unlock() }; return publicLoaded }
    var contextSize: Int { stateLock.lock(); defer { stateLock.unlock() }; return publicContextSize }

    deinit { unloadSync() }

    // MARK: Chargement / déchargement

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
        mparams.n_gpu_layers = Int32(config.gpuLayers)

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

        model = m
        ctx = c
        vocab = llama_model_get_vocab(m)
        self.config = config
        cachedTokens = []

        let size = (try? FileManager.default.attributesOfItem(atPath: modelURL.path)[.size] as? Int64) ?? 0
        let loaded = LoadedModelInfo(
            name: modelURL.deletingPathExtension().lastPathComponent,
            path: modelURL.path,
            contextTrain: Int(llama_model_n_ctx_train(m)),
            sizeBytes: size
        )
        stateLock.lock()
        publicInfo = loaded
        publicContextSize = config.contextSize
        publicLoaded = true
        stateLock.unlock()
    }

    private func unloadSync() {
        if let c = ctx { llama_free(c) }
        if let m = model { llama_model_free(m) }
        ctx = nil
        model = nil
        vocab = nil
        cachedTokens = []
        stateLock.lock()
        publicInfo = nil
        publicLoaded = false
        stateLock.unlock()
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
        let bos = llama_vocab_bos(vocab)
        if llama_vocab_get_add_bos(vocab), tokens.first != bos {
            tokens.insert(bos, at: 0)
        }
        guard !tokens.isEmpty else { throw EngineError.tokenizeFailed }

        let nCtx = config.contextSize
        if tokens.count + 8 > nCtx {
            throw EngineError.contextOverflow(needed: tokens.count, available: nCtx)
        }
        let maxNew = min(params.maxTokens, nCtx - tokens.count - 1)

        // Réutilisation du cache KV : seule la partie du prompt qui a changé est ré-évaluée.
        var common = 0
        let limit = min(cachedTokens.count, tokens.count - 1)
        while common < limit && cachedTokens[common] == tokens[common] { common += 1 }

        guard let mem = llama_get_memory(ctx) else { throw EngineError.notLoaded }
        if common < cachedTokens.count {
            if !llama_memory_seq_rm(mem, 0, llama_pos(common), -1) {
                llama_memory_clear(mem, true)
                common = 0
            }
        }
        stats.promptTokens = tokens.count
        stats.reusedTokens = common

        guard let sampler = makeSampler(params: params, vocab: vocab) else { throw EngineError.contextFailed }
        defer { llama_sampler_free(sampler) }

        func resetCache() {
            cachedTokens = []
            llama_memory_clear(mem, true)
        }

        // Évaluation du prompt par paquets de n_batch.
        let tPrompt = Date()
        var idx = common
        while idx < tokens.count {
            if cancel.isCancelled { resetCache(); throw EngineError.cancelled }
            let end = min(idx + config.batchSize, tokens.count)
            var chunk = Array(tokens[idx..<end])
            let count = Int32(chunk.count)
            let rc = chunk.withUnsafeMutableBufferPointer { buf -> Int32 in
                llama_decode(ctx, llama_batch_get_one(buf.baseAddress, count))
            }
            if rc != 0 {
                resetCache()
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
                if params.stop.contains(where: { produced.contains($0) }) { shouldStop = true }
            }

            var next = tok
            let rc = withUnsafeMutablePointer(to: &next) { p -> Int32 in
                llama_decode(ctx, llama_batch_get_one(p, 1))
            }
            if rc != 0 {
                resetCache()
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

    private func makeSampler(params: GenerationParams, vocab: OpaquePointer) -> UnsafeMutablePointer<llama_sampler>? {
        let chainParams = llama_sampler_chain_default_params()
        guard let chain = llama_sampler_chain_init(chainParams) else { return nil }

        if params.repeatPenalty > 1.0 {
            // llama.h (b11429) : (n_vocab, penalty_last_n, penalty_repeat, penalty_freq, penalty_present)
            llama_sampler_chain_add(chain, llama_sampler_init_penalties(llama_vocab_n_tokens(vocab), 64, params.repeatPenalty, 0, 0))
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

        var capacity = Int32(text.utf8.count + 16)
        var buf = [llama_token](repeating: 0, count: Int(capacity))
        var n = buf.withUnsafeMutableBufferPointer { p -> Int32 in
            llama_tokenize(vocab, text, textLen, p.baseAddress, capacity, false, parseSpecial)
        }
        if n < 0 {
            capacity = -n
            buf = [llama_token](repeating: 0, count: Int(capacity))
            n = buf.withUnsafeMutableBufferPointer { p -> Int32 in
                llama_tokenize(vocab, text, textLen, p.baseAddress, capacity, false, parseSpecial)
            }
        }
        return Array(buf.prefix(Int(max(n, 0))))
    }

    private func pieceBytes(_ token: llama_token) -> [UInt8] {
        guard let vocab else { return [] }
        var capacity: Int32 = 64
        var buf = [CChar](repeating: 0, count: Int(capacity))
        var n = buf.withUnsafeMutableBufferPointer { p -> Int32 in
            llama_token_to_piece(vocab, token, p.baseAddress, capacity, 0, true)
        }
        if n < 0 {
            capacity = -n
            buf = [CChar](repeating: 0, count: Int(capacity))
            n = buf.withUnsafeMutableBufferPointer { p -> Int32 in
                llama_token_to_piece(vocab, token, p.baseAddress, capacity, 0, true)
            }
        }
        return buf.prefix(Int(max(n, 0))).map { UInt8(bitPattern: $0) }
    }

    /// Gabarit de chat : celui du GGUF s'il est reconnu par llama.cpp, sinon ChatML (Qwen).
    private func formatPrompt(messages: [ChatMessage], model: OpaquePointer) -> String {
        let prepared = PromptTemplates.prepare(
            messages: messages, disableThinking: config.disableThinking,
            modelName: publicInfo?.name ?? "")

        guard let tmpl = llama_model_chat_template(model, nil) else {
            return PromptTemplates.chatML(prepared)
        }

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
            for p in cRoles { free(p) }
            for p in cContents { free(p) }
        }

        var capacity = max(4096, prepared.reduce(0) { $0 + $1.content.utf8.count } * 2 + 512)
        var out = [CChar](repeating: 0, count: capacity)
        let nMsg = cMessages.count

        var written = out.withUnsafeMutableBufferPointer { p -> Int32 in
            llama_chat_apply_template(tmpl, cMessages, nMsg, true, p.baseAddress, Int32(capacity))
        }
        if written > Int32(capacity) {
            capacity = Int(written) + 1
            out = [CChar](repeating: 0, count: capacity)
            written = out.withUnsafeMutableBufferPointer { p -> Int32 in
                llama_chat_apply_template(tmpl, cMessages, nMsg, true, p.baseAddress, Int32(capacity))
            }
        }
        guard written > 0 else { return PromptTemplates.chatML(prepared) }

        let bytes = out.prefix(Int(written)).map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }
}
#endif
