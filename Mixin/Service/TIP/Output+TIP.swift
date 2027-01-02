import Foundation
import TIP
import MixinClient
import MixinStorage

extension Output {
    
    init(change: KernelUtxo, asset: String, mask: String, keys: [String], lastOutput: Output) {
        self.init(id: "\(change.hash):\(change.index)".uuidDigest(),
                  transactionHash: change.hash,
                  outputIndex: change.index,
                  asset: asset,
                  amount: change.amount,
                  mask: mask,
                  keys: keys,
                  receivers: lastOutput.receivers,
                  receiversHash: lastOutput.receiversHash,
                  receiversThreshold: 1,
                  extra: "",
                  state: Output.State.pending.rawValue,
                  createdAt: Date().rfc3339String(),
                  updatedAt: "",
                  signedBy: "",
                  signedAt: "",
                  spentAt: "",
                  sequence: Self.unconfirmedSequence,
                  inscriptionHash: nil)
    }
    
    static func consolidation(
        hash: String, asset: String, amount: String, mask: String, keys: [String],
        createdAt: String, lastOutput: Output
    ) -> Output {
        Output(id: "\(hash):0".uuidDigest(),
               transactionHash: hash,
               outputIndex: 0,
               asset: asset,
               amount: amount,
               mask: mask,
               keys: keys,
               receivers: lastOutput.receivers,
               receiversHash: lastOutput.receiversHash,
               receiversThreshold: 1,
               extra: "",
               state: Output.State.unspent.rawValue,
               createdAt: createdAt,
               updatedAt: "",
               signedBy: "",
               signedAt: "",
               spentAt: "",
               sequence: Self.unconfirmedSequence,
               inscriptionHash: nil)
    }
    
}
