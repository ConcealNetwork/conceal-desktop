// Copyright (c) 2011-2017 The Cryptonote developers
// Copyright (c) 2014-2017 XDN developers
// Copyright (c) 2017 Karbowanec developers
// Copyright (c) 2017-2018 The Circle Foundation & Conceal Devs
// Copyright (c) 2018-2023 Conceal Network & Conceal Devs

// Distributed under the MIT/X11 software license, see the accompanying
// file COPYING or http://www.opensource.org/licenses/mit-license.php.

#include "CryptoNoteWrapper.h"
#include "CryptoNoteCore/CryptoNoteBasicImpl.h"
#include "CryptoNoteCore/CryptoNoteFormatUtils.h"
#include "CryptoNoteCore/Currency.h"
#include "CryptoNoteCore/TransactionExtra.h"
#include "NodeRpcProxy/NodeRpcProxy.h"
#include "CryptoNoteCore/CoreConfig.h"
#include "P2p/NetNodeConfig.h"
#include "CryptoNoteCore/Core.h"
#include "CryptoNoteProtocol/CryptoNoteProtocolHandler.h"
#include "InProcessNode/InProcessNode.h"
#include "InProcessNode/InProcessNodeErrors.h"
#include "P2p/NetNode.h"
#include "Wallet/WalletGreen.h"
#include "Logging/LoggerManager.h"
#include "System/Dispatcher.h"
#include "Settings.h"

#include <QTimer>
#include <QThread>

namespace WalletGui {

namespace {

bool parsePaymentId(const std::string& payment_id_str, crypto::Hash& payment_id) {
  return cn::parsePaymentId(payment_id_str, payment_id);
}

std::string convertPaymentId(const std::string& paymentIdString) {
  if (paymentIdString.empty()) {
    return "";
  }

  crypto::Hash paymentId;
  if (!parsePaymentId(paymentIdString, paymentId)) {
    std::stringstream errorStr;
    errorStr << "Payment id has invalid format: \"" + paymentIdString + "\", expected 64-character string";
    throw std::runtime_error(errorStr.str());
  }

  std::vector<uint8_t> extra;
  cn::BinaryArray extraNonce;
  cn::setPaymentIdToTransactionExtraNonce(extraNonce, paymentId);
  if (!cn::addExtraNonceToTransactionExtra(extra, extraNonce)) {
    std::stringstream errorStr;
    errorStr << "Something went wrong with payment_id. Please check its format: \"" + paymentIdString + "\", expected 64-character string";
    throw std::runtime_error(errorStr.str());
  }

  return std::string(extra.begin(), extra.end());
}

std::string extractPaymentId(const std::string& extra) {
  std::vector<cn::TransactionExtraField> extraFields;
  std::vector<uint8_t> extraVector;
  std::copy(extra.begin(), extra.end(), std::back_inserter(extraVector));

  std::string result;

  try {
    if (!cn::parseTransactionExtra(extraVector, extraFields)) {
      throw std::runtime_error("Can't parse extra");
    }
  } catch (...){
    return result;
  }

  cn::TransactionExtraNonce extraNonce;
  if (cn::findTransactionExtraFieldByType(extraFields, extraNonce)) {
    crypto::Hash paymentIdHash;
    if (cn::getPaymentIdFromTransactionExtraNonce(extraNonce.nonce, paymentIdHash)) {
      unsigned char* buff = reinterpret_cast<unsigned char *>(&paymentIdHash);
      for (size_t i = 0; i < sizeof(paymentIdHash); ++i) {
        result.push_back("0123456789ABCDEF"[buff[i] >> 4]);
        result.push_back("0123456789ABCDEF"[buff[i] & 15]);
      }
    }
  }

  return result;
}


}


class RpcNode : public cn::INodeObserver, public Node {
public:
  RpcNode(const cn::Currency& currency, logging::LoggerManager& logManager, INodeCallback& callback,
          const std::string& nodeHost, unsigned short nodePort)
      : m_callback(callback),
        m_currency(currency),
        m_stopEvent(m_dispatcher),
        m_node(nodeHost, nodePort),
        m_logger(logManager) {
    m_node.addObserver(this);
  }

  ~RpcNode() override = default;

  void init(const std::function<void(std::error_code)>& callback) override {
    m_node.init(callback);
    m_stopEvent.wait();
  }

  void deinit() override {
    m_dispatcher.remoteSpawn([this] {
      m_stopEvent.set();
    });
  }

  std::string convertPaymentId(const std::string& paymentIdString) override {
    return WalletGui::convertPaymentId(paymentIdString);
  }

  std::string extractPaymentId(const std::string& extra) override {
    return WalletGui::extractPaymentId(extra);
  }

  uint64_t getLastKnownBlockHeight() const override {
    return m_node.getLastKnownBlockHeight();
  }

  uint64_t getLastLocalBlockHeight() const override {
    return m_node.getLastLocalBlockHeight();
  }

  uint64_t getLastLocalBlockTimestamp() const override {
    return m_node.getLastLocalBlockTimestamp();
  }

  uint64_t getPeerCount() const override {
    return m_node.getPeerCount();
  }

  std::unique_ptr<cn::IWallet> createWallet() override {
    return std::unique_ptr<cn::IWallet>(
        new cn::WalletGreen(m_dispatcher, m_currency, m_node, m_logger));
  }

private:
  INodeCallback& m_callback;
  const cn::Currency& m_currency;
  platform_system::Dispatcher m_dispatcher;
  platform_system::Event m_stopEvent;
  cn::NodeRpcProxy m_node;
  logging::LoggerManager& m_logger;

  void peerCountUpdated(size_t count) override {
    m_callback.peerCountUpdated(*this, count);
  }

  void localBlockchainUpdated(uint32_t height) override {
    m_callback.localBlockchainUpdated(*this, height);
  }

  void lastKnownBlockHeightUpdated(uint32_t height) override {
    m_callback.lastKnownBlockHeightUpdated(*this, height);
  }
};

class InprocessNode : public cn::INodeObserver, public Node {
public:
  InprocessNode(const cn::Currency& currency, logging::LoggerManager& logManager, const cn::CoreConfig& coreConfig,
    const cn::NetNodeConfig& netNodeConfig, INodeCallback& callback) :
    m_callback(callback),
    m_currency(currency),
    m_loggerManager(logManager),
    m_coreConfig(coreConfig),
    m_netNodeConfig(netNodeConfig),
    m_protocolHandler(currency, m_dispatcher, m_core, nullptr, logManager),
    m_core(currency, &m_protocolHandler, logManager, false, false),
    m_nodeServer(m_dispatcher, m_protocolHandler, logManager),
    m_node(m_core, m_protocolHandler) {

    cn::Checkpoints checkpoints(logManager);
    checkpoints.set_testnet(Settings::instance().isTestnet());
    checkpoints.load_checkpoints();
    checkpoints.load_checkpoints_from_dns();
    m_core.set_checkpoints(std::move(checkpoints));
    m_core.set_cryptonote_protocol(&m_protocolHandler);
    m_protocolHandler.set_p2p_endpoint(&m_nodeServer);
  }

  ~InprocessNode() override = default;

  void init(const std::function<void(std::error_code)>& callback) override {
    m_init_failure_kind = InitFailureKind::None;
    try {
      if (!m_core.init(m_coreConfig, cn::MinerConfig(), true)) {
        m_init_failure_kind = InitFailureKind::Blockchain;
        callback(make_error_code(cn::error::NOT_INITIALIZED));
        return;
      }

      if (!m_nodeServer.init(m_netNodeConfig)) {
        m_init_failure_kind = InitFailureKind::Other;
        callback(make_error_code(cn::error::NOT_INITIALIZED));
        return;
      }
    } catch (const std::runtime_error& e) {
      const std::string message = e.what();
      if (message.find("bind failed") != std::string::npos) {
        m_init_failure_kind = InitFailureKind::P2pBind;
      } else {
        m_init_failure_kind = InitFailureKind::Other;
      }
      callback(make_error_code(cn::error::NOT_INITIALIZED));
      return;
    }

    m_node.init([this, callback](std::error_code ec) {
      m_node.addObserver(this);
      callback(ec);
    });

    m_nodeServer.run();
    m_nodeServer.deinit();
    m_node.shutdown();
    m_core.deinit();
  }

  void deinit() override {
    m_nodeServer.sendStopSignal();
  }

  std::string convertPaymentId(const std::string& paymentIdString) override {
    return WalletGui::convertPaymentId(paymentIdString);
  }

  std::string extractPaymentId(const std::string& extra) override {
    return WalletGui::extractPaymentId(extra);
  }

  uint64_t getLastKnownBlockHeight() const override {
    return m_node.getLastKnownBlockHeight();
  }

  uint64_t getLastLocalBlockHeight() const override {
    return m_node.getLastLocalBlockHeight();
  }

  uint64_t getLastLocalBlockTimestamp() const override {
    return m_node.getLastLocalBlockTimestamp();
  }

  uint64_t getPeerCount() const override {
    return m_node.getPeerCount();
  }

  std::unique_ptr<cn::IWallet> createWallet() override {
    return std::unique_ptr<cn::IWallet>(
        new cn::WalletGreen(m_dispatcher, m_currency, m_node, m_loggerManager));
  }

  InitFailureKind getInitFailureKind() const override {
    return m_init_failure_kind;
  }

private:
  INodeCallback& m_callback;
  const cn::Currency& m_currency;
  platform_system::Dispatcher m_dispatcher;
  logging::LoggerManager& m_loggerManager;
  cn::CoreConfig m_coreConfig;
  cn::NetNodeConfig m_netNodeConfig;
  cn::CryptoNoteProtocolHandler m_protocolHandler;
  cn::core m_core;
  cn::NodeServer m_nodeServer;
  cn::InProcessNode m_node;
  std::future<bool> m_nodeServerFuture;
  InitFailureKind m_init_failure_kind = InitFailureKind::None;

  void peerCountUpdated(size_t count) override {
    m_callback.peerCountUpdated(*this, count);
  }

  void localBlockchainUpdated(uint32_t height) override {
    m_callback.localBlockchainUpdated(*this, height);
  }

  void lastKnownBlockHeightUpdated(uint32_t height) override {
    m_callback.lastKnownBlockHeightUpdated(*this, height);
  }
};

Node* createRpcNode(const cn::Currency& currency, logging::LoggerManager& logManager, INodeCallback& callback, const std::string& nodeHost, unsigned short nodePort) {
  return new RpcNode(currency, logManager, callback, nodeHost, nodePort);
}

Node* createInprocessNode(const cn::Currency& currency, logging::LoggerManager& logManager,
  const cn::CoreConfig& coreConfig, const cn::NetNodeConfig& netNodeConfig, INodeCallback& callback) {
  return new InprocessNode(currency, logManager, coreConfig, netNodeConfig, callback);
}

}
