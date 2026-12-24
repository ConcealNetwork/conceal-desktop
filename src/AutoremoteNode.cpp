// Copyright (c) 2018-2026 Conceal Network & Conceal Devs

// Distributed under the MIT/X11 software license, see the accompanying
// file COPYING or http://www.opensource.org/licenses/mit-license.php.

#include "AutoremoteNode.h"

#include <QJsonDocument>
#include <QJsonObject>
#include <QJsonParseError>
#include <QUrl>

namespace WalletGui
{

  bool isValidNodeAddress(const QString& _address)
  {
    if (_address.isEmpty())
    {
      return false;
    }

    const QString withScheme = _address.contains("://") ? _address : QString("http://") + _address;
    const QUrl url(withScheme, QUrl::StrictMode);
    if (!url.isValid() || url.scheme() != "http" || !url.userInfo().isEmpty() ||
        url.host().isEmpty())
    {
      return false;
    }

    const int port = url.port();
    return port >= 1 && port <= 65535 && url.path().isEmpty() && !url.hasQuery() &&
           !url.hasFragment();
  }

  QString parsePoolRandomUrl(const QByteArray& _body)
  {
    QJsonParseError error;
    const QJsonDocument doc = QJsonDocument::fromJson(_body, &error);
    if (error.error != QJsonParseError::NoError || !doc.isObject())
    {
      return QString();
    }

    const QJsonObject obj = doc.object();
    const QJsonValue success = obj.value("success");
    const QJsonValue url = obj.value("url");
    if (!success.isBool() || !success.toBool() || !url.isString())
    {
      return QString();
    }

    const QString address = url.toString();
    return isValidNodeAddress(address) ? address : QString();
  }

  QString chooseAutoremoteNode(const QString& _poolUrl, const QString& _savedNode)
  {
    if (isValidNodeAddress(_poolUrl))
    {
      return _poolUrl;
    }

    if (isValidNodeAddress(_savedNode))
    {
      return _savedNode;
    }

    return QString();
  }

}  // namespace WalletGui
