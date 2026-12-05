import assert from 'node:assert/strict';
import { ZeroHash, encodeBytes32String as id } from 'ethers';
import { connectLocal, readHead, readMetadata } from './local-chain.js';
import { verifyPdf } from './passports.js';

const roles = { Supplier: 1n, Carrier: 2n, Station: 3n };
const saleStates = ['NeverPublished', 'Available', 'Expired', 'Withdrawn'];
const routeFields = ['batchId', 'carrierId', 'truckId', 'compartmentId', 'hoseId', 'stationId'];
const route = dispatch => routeFields.map(field => id(dispatch[field]));
const address = signer => signer.toLowerCase();

async function run(command, boundary) {
  const data = await readMetadata();
  const chain = await connectLocal();
  const { provider, participants } = chain;
  try {
    const accounts = (await provider.send('eth_accounts', [])).map(address);
    const expected = [data.administrator, ...data.participants, ...data.hoses];
    assert.equal(new Set(expected.map(account => account.signer)).size, expected.length, 'Тестовые ключи должны различаться.');
    for (const { accountIndex, signer } of expected) {
      assert.equal(accounts[accountIndex], signer, `Аккаунт Anvil ${accountIndex} отличается от учебного.`);
    }
    assert.equal(address(await participants.admin()), data.administrator.signer, 'Администратор реестра отличается от учебного.');
    await execute(command, boundary, chain, data);
  } finally {
    provider.destroy();
  }
}

async function execute(command, boundary, chain, data) {
  const { provider, trace, participants } = chain;
  const sale = data.sales[0];
  const firstDelivery = sale.deliveryIds[0];
  const stationArgs = [id(sale.stationId), id(sale.tankId)];
  const getSale = () => trace.getSale(...stationArgs);
  const admin = data.administrator.signer;

  async function send(contract, signer, method, args, label) {
    const sender = await provider.getSigner(signer);
    const tx = await contract.connect(sender)[method](...args);
    const receipt = await tx.wait(1, 15_000);
    assert.equal(receipt.status, 1);
    console.log(`${label} ${receipt.hash} (${signer})`);
  }

  async function prepare() {
    for (const passport of data.passports) {
      const { status } = await verifyPdf(passport.pdfPath, passport.sha256);
      assert.equal(status, 'Verified', passport.passportId);
    }
    for (const entry of data.participants) {
      const key = id(entry.participantId);
      const current = await participants.getParticipant(key);
      if (current.id === ZeroHash) {
        await send(participants, admin, 'setParticipant', [key, roles[entry.role], entry.signer], entry.participantId);
      } else {
        assert.deepEqual([current.role, address(current.signer), current.active],
          [roles[entry.role], entry.signer, true], entry.participantId);
      }
    }
    for (const entry of data.hoses) {
      const key = id(entry.hoseId);
      const current = await participants.getHose(key);
      if (current.id === ZeroHash) {
        await send(participants, admin, 'setHose', [key, id(entry.carrierId), entry.signer], entry.hoseId);
      } else {
        assert.deepEqual([current.carrierId, address(current.signer), current.active],
          [id(entry.carrierId), entry.signer, true], entry.hoseId);
      }
    }
    for (const entry of data.passports) {
      const key = id(entry.batchId);
      const fields = [id(entry.supplierId), id(entry.grade), id(entry.passportId), entry.sha256];
      const current = await trace.getBatch(key);
      if (current.id === ZeroHash) {
        await send(trace, entry.signer, 'registerBatch', [key, ...fields], entry.batchId);
      } else {
        assert.deepEqual([current.supplierId, current.grade, current.passportId, current.sha256, address(current.signer)],
          [...fields, entry.signer], entry.batchId);
      }
    }
    for (const dispatch of data.dispatches) {
      const key = id(dispatch.deliveryId);
      const current = await trace.getDelivery(key);
      if (current.id === ZeroHash) {
        await send(trace, dispatch.signer, 'dispatchDelivery', [key, route(dispatch)],
          `${dispatch.deliveryId} → ${dispatch.stationId}`);
      } else {
        assert.deepEqual([...current.route, address(current.signer)], [...route(dispatch), dispatch.signer], dispatch.deliveryId);
      }
    }
  }

  async function unloadArgs(deliveryId) {
    const entry = data.unloads.find(item => item.deliveryId === deliveryId);
    const block = await provider.getBlock('latest');
    return [id(deliveryId), id(entry.unloadId), route(entry), block.timestamp];
  }

  async function unload(deliveryId) {
    const entry = data.unloads.find(item => item.deliveryId === deliveryId);
    const current = await trace.getDelivery(id(deliveryId));
    if (current.state === 1n) {
      await send(trace, entry.signer, 'recordUnload', await unloadArgs(deliveryId), entry.unloadId);
    } else {
      const recorded = await trace.getUnload(current.unloadId);
      assert.deepEqual([recorded.id, recorded.deliveryId, address(recorded.signer)],
        [id(entry.unloadId), id(deliveryId), entry.signer], deliveryId);
    }
  }

  function acceptanceArgs(entry) {
    return [id(entry.deliveryId), id(entry.unloadId), id(entry.tankId)];
  }

  async function accept(deliveryId) {
    await unload(deliveryId);
    const entry = data.acceptances.find(item => item.deliveryId === deliveryId);
    const current = await trace.getAcceptance(id(deliveryId));
    if (current.deliveryId === ZeroHash) {
      await send(trace, entry.signer, 'acceptDelivery', acceptanceArgs(entry), `Приёмка ${deliveryId}`);
    } else {
      assert.deepEqual([current.stationId, current.tankId, current.unloadId, address(current.signer)],
        [id(entry.stationId), id(entry.tankId), id(entry.unloadId), entry.signer], deliveryId);
    }
  }

  async function publish(deliveryIds) {
    for (const deliveryId of deliveryIds) await accept(deliveryId);
    const ids = deliveryIds.map(id);
    const [current, state] = await getSale();
    if (state !== 1n || JSON.stringify(ids) !== JSON.stringify([...current.deliveryIds])) {
      await send(trace, sale.signer, 'publishSale', [...stationArgs, ids], `Продажа ${deliveryIds.join(', ')}`);
    }
    assert.equal((await getSale())[1], 1n);
  }

  async function expectRejection(signer, method, args, expectedError) {
    const [deliveryId, unloadId] = args;
    async function snapshot() {
      const records = await Promise.all([
        trace.getDelivery(deliveryId), trace.getUnload(unloadId),
        trace.getAcceptance(deliveryId), getSale().then(([current]) => current),
      ]);
      return records.map(record => record.toArray(true));
    }
    const before = await snapshot();
    const action = trace.connect(await provider.getSigner(signer))[method];
    await assert.rejects(() => action.staticCall(...args), error => error.revert?.name === expectedError);

    // Указание газа позволяет включить ожидаемо отклонённую транзакцию в блок.
    const tx = await action.send(...args, { gasLimit: 500_000n });
    const receipt = await tx.wait(1, 15_000).catch(error => {
      if (error.code === 'CALL_EXCEPTION' && error.receipt?.status === 0) return error.receipt;
      throw error;
    });
    assert.equal(receipt.status, 0);
    assert.equal(address(receipt.from), signer);
    assert.equal(receipt.logs.length, 0);
    assert.deepEqual(await snapshot(), before);
    console.log(`${expectedError} ${receipt.hash} (${signer}), status=0, events=0`);
  }

  async function expiry() {
    const [current] = await getSale();
    assert.equal(current.forSale, true, 'Сначала опубликуйте продажу.');
    const offsets = { before: -1, at: 0, after: 1 };
    for (const point of boundary ? [boundary] : Object.keys(offsets)) {
      const timestamp = Number(current.expiresAt) + offsets[point];
      const head = await readHead(chain);
      assert.ok(head.timestamp < timestamp, 'Этот момент уже прошёл. Опубликуйте продажу заново.');
      await provider.send('evm_setNextBlockTimestamp', [timestamp]);
      await provider.send('evm_mine', []);
      const block = await provider.getBlock('latest');
      const [, state] = await trace.getSale(...stationArgs, { blockTag: block.number });
      assert.equal(block.timestamp, timestamp);
      assert.equal(state, point === 'before' ? 1n : 2n);
      console.log(`${point} +${timestamp - Number(current.updatedAt)} s ${saleStates[Number(state)]}`);
    }
  }

  await prepare();
  switch (command) {
    case 'prepare':
      console.log('Реестры и отгрузки готовы.');
      break;
    case 'accept':
      await accept(firstDelivery);
      console.log(`Статус продажи ${saleStates[Number((await getSale())[1])]}`);
      break;
    case 'happy':
      await publish([firstDelivery]);
      break;
    case 'mixed':
      await publish(sale.deliveryIds);
      break;
    case 'wrong-hose': {
      const entry = data.unloads.find(item => item.deliveryId === firstDelivery);
      const other = data.hoses.find(hose => hose.hoseId !== entry.hoseId);
      await expectRejection(other.signer, 'recordUnload', await unloadArgs(firstDelivery), 'Unauthorized');
      break;
    }
    case 'wrong-station': {
      await unload(firstDelivery);
      const other = data.participants.find(entry => entry.role === 'Station' && entry.participantId !== sale.stationId);
      const entry = data.acceptances.find(item => item.deliveryId === firstDelivery);
      await expectRejection(other.signer, 'acceptDelivery', acceptanceArgs(entry), 'Unauthorized');
      break;
    }
    case 'repeat-unload': {
      await unload(firstDelivery);
      const entry = data.unloads.find(item => item.deliveryId === firstDelivery);
      await expectRejection(entry.signer, 'recordUnload', await unloadArgs(firstDelivery), 'InvalidDeliveryState');
      break;
    }
    case 'passport': {
      const { batchId, alteredPdfPath, missingPdfPath } = data.passportCheck;
      const { passportId, sha256 } = await trace.getBatch(id(batchId));
      const passport = data.passports.find(entry => entry.batchId === batchId);
      assert.equal(passportId, id(passport.passportId));
      for (const [path, expected] of [[passport.pdfPath, 'Verified'], [alteredPdfPath, 'HashMismatch'],
        [missingPdfPath, 'MissingFile']]) {
        const { status } = await verifyPdf(path, sha256);
        assert.equal(status, expected);
        console.log(`${batchId} ${path} ${status}`);
      }
      break;
    }
    case 'expiry':
      await expiry();
      break;
    case 'withdraw': {
      const [current, state] = await getSale();
      if (state !== 3n) {
        assert.equal(current.forSale, true, 'Сначала опубликуйте продажу.');
        await send(trace, sale.signer, 'withdrawSale', stationArgs, 'Снятие с продажи');
      }
      assert.equal((await getSale())[1], 3n);
      console.log('Withdrawn');
      break;
    }
  }
}

const [command, boundary, ...extra] = process.argv.slice(2);
const commands = ['prepare', 'accept', 'happy', 'mixed', 'wrong-hose', 'wrong-station', 'repeat-unload', 'passport', 'expiry', 'withdraw'];
if (!commands.includes(command) || extra.length || (boundary && (command !== 'expiry' || !['before', 'at', 'after'].includes(boundary)))) {
  console.error(`npm run demo -- <${commands.join('|')}>\nГраницы expiry: before, at, after.`);
  process.exitCode = 1;
} else {
  try {
    await run(command, boundary);
  } catch (error) {
    console.error(error.shortMessage ?? error.message);
    process.exitCode = 1;
  }
}
