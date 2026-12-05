const query = document.querySelector('#query');
const available = document.querySelector('#available');
const results = document.querySelector('#stations');
const message = document.querySelector('#message');
const network = document.querySelector('#network');
const dateFormat = new Intl.DateTimeFormat('ru-RU', { dateStyle: 'medium', timeStyle: 'medium' });
const numberFormat = new Intl.NumberFormat('ru-RU');
const statuses = {
  available: 'В наличии', unpublished: 'Продажа не опубликована',
  expired: 'Срок наличия истёк', withdrawn: 'Снято с продажи',
};
const passportStatuses = {
  Verified: 'Отпечаток паспорта совпадает',
  MissingFile: 'Файл паспорта недоступен',
  ReadError: 'Не удалось прочитать файл паспорта',
  HashMismatch: 'Отпечаток паспорта не совпадает с записью в реестре',
  MissingMetadata: 'Сведения о паспорте недоступны',
  MetadataMismatch: 'Данные паспорта не совпадают с реестром',
  UnknownBatch: 'Партия не найдена в реестре',
  ChainUnavailable: 'Локальная сеть недоступна',
};
const eventNames = {
  BatchRegistered: 'Регистрация партии и паспорта', DeliveryDispatched: 'Отгрузка',
  UnloadRecorded: 'Слив', DeliveryAccepted: 'Приёмка', SaleUpdated: 'Публикация продажи',
};
const fileLabels = {
  original: 'Сверить оригинал', altered: 'Проверить изменённую копию', missing: 'Проверить отсутствующий файл',
};
const openDetails = new Set();
const pdfLinks = new Set();
let stations = [];
let ready = false;
let renderedResults;

function node(tag, content, className) {
  const element = document.createElement(tag);
  if (content !== undefined) element.textContent = content;
  if (className) element.className = className;
  return element;
}

function time(seconds) {
  const date = new Date(seconds * 1000);
  const element = node('time', dateFormat.format(date));
  element.dateTime = date.toISOString();
  return element;
}

function gradeLabel(grade) {
  return grade.replace(/^AI(?=-|$)/, 'АИ');
}

function field(list, label, value, mono = false) {
  if (value === undefined || value === null) return;
  const detail = node('dd', undefined, mono ? 'mono' : undefined);
  detail.append(value);
  list.append(node('dt', label), detail);
}

function details(key, label, className) {
  const wrapper = node('details', undefined, className);
  wrapper.open = openDetails.has(key);
  wrapper.addEventListener('toggle', () => {
    if (wrapper.open) openDetails.add(key);
    else openDetails.delete(key);
  });
  wrapper.append(node('summary', label));
  return wrapper;
}

function deliveryView(delivery, key) {
  const wrapper = details(key, `Поставка ${delivery.deliveryId}`, 'delivery');
  const route = node('dl', undefined, 'fields');
  field(route, 'АЗС', delivery.stationId, true);
  field(route, 'Резервуар', delivery.tankId, true);
  field(route, 'Перевозчик', delivery.carrierId, true);
  field(route, 'Бензовоз', delivery.truckId, true);
  field(route, 'Отсек', delivery.compartmentId, true);
  field(route, 'Рукав', delivery.hoseId, true);
  const history = node('ol', undefined, 'history');
  for (const event of delivery.history) {
    const item = node('li');
    const heading = event.type === 'SaleUpdated' && !event.forSale ? 'Снятие с продажи' : eventNames[event.type];
    const record = node('dl', undefined, 'fields');
    field(record, 'Время в реестре', time(event.timestamp));
    field(record, 'Подписант', event.signer, true);
    field(record, 'Паспорт', event.passportId, true);
    field(record, 'Слив', event.unloadId, true);
    field(record, 'Время устройства', event.occurredAt && time(event.occurredAt));
    field(record, 'Резервуар', event.tankId, true);
    field(record, 'Транзакция', event.txHash, true);
    item.append(node('h5', heading), record);
    history.append(item);
  }
  wrapper.append(route, history);
  return wrapper;
}

function passportControls(batch) {
  const controls = node('div', undefined, 'passport-controls');
  const actions = node('div', undefined, 'actions');
  const feedback = node('p', undefined, 'passport-status');
  feedback.setAttribute('role', 'status');
  const open = node('a', 'Открыть PDF', 'button button-primary');
  open.target = '_blank';
  open.rel = 'noopener';
  open.hidden = true;
  actions.append(open);
  const buttons = [];
  for (const variant of batch.passport.hasScenario ? Object.keys(fileLabels) : ['original']) {
    const button = node('button', fileLabels[variant], 'button');
    button.type = 'button';
    buttons.push(button);
    actions.append(button);
    button.addEventListener('click', async () => {
      for (const control of buttons) control.disabled = true;
      if (!open.hidden) {
        URL.revokeObjectURL(open.href);
        pdfLinks.delete(open.href);
        open.removeAttribute('href');
        open.hidden = true;
      }
      feedback.dataset.state = '';
      feedback.textContent = 'Проверяем SHA-256…';
      try {
        const response = await fetch(`/api/passports/${batch.batchId}/${variant}`);
        if (!response.ok) {
          const outcome = await response.json();
          feedback.dataset.state = 'failed';
          feedback.textContent = passportStatuses[outcome.status] ?? passportStatuses.ReadError;
        } else {
          const pdf = await response.blob();
          if (!controls.isConnected) return;
          const href = URL.createObjectURL(pdf);
          pdfLinks.add(href);
          open.href = href;
          open.hidden = false;
          feedback.dataset.state = 'verified';
          feedback.textContent = passportStatuses.Verified;
        }
      } catch {
        feedback.dataset.state = 'failed';
        feedback.textContent = passportStatuses.ReadError;
      } finally {
        for (const control of buttons) control.disabled = false;
      }
    });
  }
  controls.append(actions, feedback);
  return controls;
}

function batchView(batch, key) {
  const wrapper = details(`${key}/${batch.batchId}`, `Партия ${batch.batchId} · ${batch.passportId}`, 'batch');
  const fields = node('dl', undefined, 'fields');
  field(fields, 'SHA-256 в реестре', batch.sha256, true);
  if (batch.passport) {
    field(fields, 'Номер паспорта', batch.passport.number);
    field(fields, 'Дата выдачи', batch.passport.issuedOn);
    field(fields, 'Изготовитель', batch.passport.manufacturer);
    wrapper.append(fields, passportControls(batch));
    const table = node('table');
    table.append(node('caption', 'Показатели испытаний'));
    const header = table.createTHead().insertRow();
    for (const label of ['Показатель', 'Значение', 'Партия']) {
      const th = node('th', label);
      th.scope = 'col';
      header.append(th);
    }
    const rows = table.createTBody();
    for (const test of batch.passport.tests) {
      const row = rows.insertRow();
      row.append(node('td', test.name), node('td', `${numberFormat.format(test.value)} ${test.unit}`), node('td', batch.batchId, 'mono'));
    }
    wrapper.append(table);
  } else {
    wrapper.append(fields, node('p', passportStatuses[batch.metadataStatus], 'notice'));
  }
  for (const delivery of batch.deliveries) {
    wrapper.append(deliveryView(delivery, `${key}/${delivery.deliveryId}`));
  }
  return wrapper;
}

function stationView(station) {
  const card = node('article', undefined, 'station');
  const header = node('header', undefined, 'station-header');
  header.append(node('p', station.stationId, 'station-id mono'), node('h2', station.name), node('p', station.address, 'address'));
  const offers = node('div', undefined, 'offers');
  card.append(header, offers);
  for (const offer of station.offers) {
    const section = node('section', undefined, 'offer');
    const title = node('div', undefined, 'offer-title');
    const label = offer.tankId ? `${gradeLabel(offer.grade)} · ${offer.tankId}` : gradeLabel(offer.grade);
    title.append(node('h3', label), node('span', statuses[offer.status], `badge badge-${offer.status}`));
    const dates = node('dl', undefined, 'fields dates');
    field(dates, 'Обновлено', offer.updatedAt ? time(offer.updatedAt) : '—');
    field(dates, 'Актуально до', offer.expiresAt && time(offer.expiresAt));
    section.append(title, dates);
    if (offer.status !== 'unpublished' && offer.batches.length > 1) {
      section.append(node('p', 'Смешанное хранение. Для каждой партии указан её паспорт.', 'notice'));
    }
    const batchGroup = node('div', undefined, 'batches');
    const key = `${station.stationId}/${offer.tankId}/${offer.grade}/${offer.batches[0].deliveries[0].deliveryId}`;
    for (const batch of offer.batches) batchGroup.append(batchView(batch, key));
    section.append(batchGroup);
    offers.append(section);
  }
  return card;
}

function render() {
  const term = query.value.trim().toUpperCase();
  const matches = stations.map(station => ({
    ...station,
    offers: station.offers.filter(offer => (!available.checked || offer.status === 'available')
      && (offer.grade.includes(term) || gradeLabel(offer.grade).includes(term)
        || offer.batches.some(batch => batch.batchId.includes(term)))),
  })).filter(station => station.offers.length);

  if (ready) {
    const status = matches.length ? `Найдено АЗС: ${matches.length}` :
      (stations.length ? 'По этому запросу нет АЗС с выбранным статусом.' : 'Поставок в реестре пока нет.');
    if (message.textContent !== status) message.textContent = status;
  }
  const content = JSON.stringify(matches);
  if (content === renderedResults) return;
  renderedResults = content;
  for (const url of pdfLinks) URL.revokeObjectURL(url);
  pdfLinks.clear();
  results.replaceChildren(...matches.map(stationView));
}

async function refresh() {
  try {
    const response = await fetch('/api/stations');
    if (!response.ok) throw new Error('RPC unavailable');
    const snapshot = await response.json();
    stations = snapshot.stations;
    ready = true;
    network.textContent = `Anvil · сеть ${snapshot.chainId} · блок ${snapshot.block}`;
    network.title = `Время блока: ${dateFormat.format(snapshot.timestamp * 1000)}`;
  } catch {
    stations = [];
    ready = false;
    network.textContent = 'Anvil недоступен';
    network.removeAttribute('title');
    message.textContent = 'Не удалось прочитать реестры. Проверьте Anvil и файл развёртывания.';
  }
  render();
  window.setTimeout(refresh, 3000);
}

document.querySelector('.filters').addEventListener('submit', event => event.preventDefault());
query.addEventListener('input', render);
available.addEventListener('change', render);
refresh();
