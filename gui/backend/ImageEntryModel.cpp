#include "gui/backend/ImageEntryModel.h"

#include <QFileInfo>
#include <QVector>

namespace gui {
namespace {
void InferRowFromPath(ImageRow &row, const QString &strPath)
{
	if (!row.name.trimmed().isEmpty() || strPath.isEmpty())
		return;
	const QFileInfo info(strPath);
	const QString fileName = info.fileName();
	const QString lower = fileName.toLower();
	if (lower.endsWith(QStringLiteral(".bin")) && lower.contains(QStringLiteral("loader"))) {
		row.name = QStringLiteral("Loader");
		row.isLoader = true;
		if (row.addr.trimmed().isEmpty())
			row.addr = QStringLiteral("-");
	} else if (lower.startsWith(QStringLiteral("parameter")) && lower.endsWith(QStringLiteral(".txt"))) {
		row.name = QStringLiteral("parameter");
		row.isLoader = false;
		if (row.addr.trimmed().isEmpty())
			row.addr = QStringLiteral("-");
	} else {
		row.name = info.completeBaseName();
		row.isLoader = (row.name.compare(QStringLiteral("Loader"), Qt::CaseInsensitive) == 0);
	}
}
}

ImageEntryModel::ImageEntryModel(QObject *parent)
	: QAbstractListModel(parent)
{
}

int ImageEntryModel::rowCount(const QModelIndex &parent) const
{
	if (parent.isValid())
		return 0;
	return m_rows.size();
}

QVariant ImageEntryModel::data(const QModelIndex &index, int iRole) const
{
	if (!index.isValid() || index.row() < 0 || index.row() >= m_rows.size())
		return QVariant();
	const ImageRow &row = m_rows[index.row()];
	switch (iRole) {
	case NoRole:         return index.row() + 1;
	case SelectableRole: return row.selectable;
	case CheckedRole:    return row.checked;
	case StorageRole:    return row.storage;
	case AddrRole:       return row.addr;
	case NameRole:       return row.name;
	case PathRole:       return row.path;
	case IsLoaderRole:   return row.isLoader;
	default:             return QVariant();
	}
}

QHash<int, QByteArray> ImageEntryModel::roleNames() const
{
	QHash<int, QByteArray> roles;
	roles[NoRole] = "no";
	roles[SelectableRole] = "selectable";
	roles[CheckedRole] = "checked";
	roles[StorageRole] = "storage";
	roles[AddrRole] = "addr";
	roles[NameRole] = "name";
	roles[PathRole] = "path";
	roles[IsLoaderRole] = "isLoader";
	return roles;
}

int ImageEntryModel::checkableCount() const
{
	int iCount = 0;
	for (int i = 0; i < m_rows.size(); i++)
		if (m_rows[i].selectable)
			iCount++;
	return iCount;
}

int ImageEntryModel::checkedCount() const
{
	int iCount = 0;
	for (int i = 0; i < m_rows.size(); i++)
		if (m_rows[i].selectable && m_rows[i].checked)
			iCount++;
	return iCount;
}

void ImageEntryModel::SetRows(const QList<ImageRow> &rows)
{
	beginResetModel();
	m_rows = rows;
	endResetModel();
	emit countChanged();
	emit countsChanged();
}

void ImageEntryModel::Clear()
{
	if (m_rows.isEmpty())
		return;
	beginResetModel();
	m_rows.clear();
	endResetModel();
	emit countChanged();
	emit countsChanged();
}

int ImageEntryModel::addRow(const QString &strName, const QString &strAddr,
                            const QString &strPath, bool bIsLoader)
{
	const int pos = m_rows.size();
	ImageRow row;
	row.storage = QStringLiteral("-");
	row.name = strName;
	row.addr = strAddr;
	row.path = strPath.trimmed();
	row.isLoader = bIsLoader || (strName.trimmed().compare(QStringLiteral("Loader"), Qt::CaseInsensitive) == 0);
	if (!row.path.isEmpty()) {
		InferRowFromPath(row, row.path);
		row.selectable = true;
		row.checked = true;
	}
	beginInsertRows(QModelIndex(), pos, pos);
	m_rows.append(row);
	endInsertRows();
	emit countChanged();
	emit countsChanged();
	return pos;
}

void ImageEntryModel::removeRow(int iRow)
{
	if (iRow < 0 || iRow >= m_rows.size())
		return;
	beginRemoveRows(QModelIndex(), iRow, iRow);
	m_rows.removeAt(iRow);
	endRemoveRows();
	emit countChanged();
	emit countsChanged();
}

void ImageEntryModel::setChecked(int iRow, bool bChecked)
{
	if (iRow < 0 || iRow >= m_rows.size())
		return;
	if (!m_rows[iRow].selectable)
		return;
	if (m_rows[iRow].checked == bChecked)
		return;
	m_rows[iRow].checked = bChecked;
	QModelIndex idx = index(iRow, 0);
	emit dataChanged(idx, idx, QVector<int>() << CheckedRole);
	emit countsChanged();
}

void ImageEntryModel::setAllChecked(bool bChecked)
{
	bool bChanged = false;
	for (int i = 0; i < m_rows.size(); i++) {
		if (!m_rows[i].selectable || m_rows[i].checked == bChecked)
			continue;
		m_rows[i].checked = bChecked;
		bChanged = true;
	}
	if (!bChanged)
		return;
	if (!m_rows.isEmpty())
		emit dataChanged(index(0, 0), index(m_rows.size() - 1, 0), QVector<int>() << CheckedRole);
	emit countsChanged();
}

void ImageEntryModel::setName(int iRow, const QString &strName)
{
	if (iRow < 0 || iRow >= m_rows.size())
		return;
	const bool isLoader = (strName.trimmed().compare(QStringLiteral("Loader"), Qt::CaseInsensitive) == 0);
	if (m_rows[iRow].name == strName && m_rows[iRow].isLoader == isLoader)
		return;
	m_rows[iRow].name = strName;
	m_rows[iRow].isLoader = isLoader;
	QModelIndex idx = index(iRow, 0);
	emit dataChanged(idx, idx, QVector<int>() << NameRole << IsLoaderRole);
}

void ImageEntryModel::setAddr(int iRow, const QString &strAddr)
{
	if (iRow < 0 || iRow >= m_rows.size())
		return;
	if (m_rows[iRow].addr == strAddr)
		return;
	m_rows[iRow].addr = strAddr;
	m_rows[iRow].count = 0;
	QModelIndex idx = index(iRow, 0);
	emit dataChanged(idx, idx, QVector<int>() << AddrRole);
}

void ImageEntryModel::editPath(int iRow, const QString &strPath)
{
	if (iRow < 0 || iRow >= m_rows.size())
		return;
	ImageRow &row = m_rows[iRow];
	const bool hasPath = !strPath.trimmed().isEmpty();
	const bool wasSelectable = row.selectable;
	const bool wasChecked = row.checked;
	if (row.path == strPath && wasSelectable == hasPath)
		return;
	row.path = strPath;
	row.selectable = hasPath;
	if (!hasPath)
		row.checked = false;
	else if (!wasSelectable)
		row.checked = true;
	QModelIndex idx = index(iRow, 0);
	emit dataChanged(idx, idx, QVector<int>() << PathRole << SelectableRole << CheckedRole);
	if (wasSelectable != row.selectable || wasChecked != row.checked)
		emit countsChanged();
}

void ImageEntryModel::setPath(int iRow, const QString &strPath)
{
	if (iRow < 0 || iRow >= m_rows.size())
		return;
	ImageRow &row = m_rows[iRow];
	const QString strValue = strPath.trimmed();
	const bool hasPath = !strValue.isEmpty();
	const bool wasSelectable = row.selectable;
	const bool wasChecked = row.checked;
	const QString prevName = row.name;
	const QString prevAddr = row.addr;
	const bool prevLoader = row.isLoader;
	row.path = strValue;
	row.selectable = hasPath;
	if (!hasPath) {
		row.checked = false;
	} else {
		if (!wasSelectable)
			row.checked = true;
		InferRowFromPath(row, strValue);
	}
	QModelIndex idx = index(iRow, 0);
	QVector<int> roles{PathRole, SelectableRole, CheckedRole};
	if (row.name != prevName) roles << NameRole;
	if (row.addr != prevAddr) roles << AddrRole;
	if (row.isLoader != prevLoader) roles << IsLoaderRole;
	emit dataChanged(idx, idx, roles);
	if (wasSelectable != row.selectable || wasChecked != row.checked)
		emit countsChanged();
}

}
