window.downloadWashExcel = bytes => {
  const blob = new Blob([bytes], {type: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'});
  const url = URL.createObjectURL(blob);
  const link = document.createElement('a');
  link.href = url;
  link.download = 'OtoWashio-' + new Date().toISOString().slice(0, 10) + '.xlsx';
  link.click();
  setTimeout(() => URL.revokeObjectURL(url), 60000);
};
